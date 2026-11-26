# ------------------------------------------------------------------------------
# 1. VPC CONFIGURATION
# ------------------------------------------------------------------------------
module "vpc" {
  source = "./modules/vpc"

  vpc_name                = var.network_name
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"

  subnets = [
    {
      name                     = "${var.network_name}-workload-subnet"
      ip_cidr_range            = var.workload_subnet_cidr
      region                   = var.region
      description              = "Subnet for workloads and PSC Load Balancer internal VIP"
      private_ip_google_access = true
    },
    {
      name          = "${var.network_name}-proxy-subnet"
      ip_cidr_range = var.proxy_subnet_cidr
      region        = var.region
      description   = "Regional proxy-only subnet for Envoy-based Internal Application Load Balancers"
      purpose       = "REGIONAL_MANAGED_PROXY"
      role          = "ACTIVE"
    }
  ]

  firewall_data = [
    {
      name          = "${var.network_name}-allow-client-to-ilb"
      description   = "Allow internal clients to access the Load Balancer on port 443"
      direction     = "INGRESS"
      priority      = 1000
      source_ranges = var.cloud_armor_allowed_ip_ranges
      allow_list = [
        {
          protocol = "tcp"
          ports    = ["443"]
        }
      ]
    },
    {
      name          = "${var.network_name}-allow-proxy-to-backends"
      description   = "Allow Envoy proxies in proxy-only subnet to communicate with backends"
      direction     = "INGRESS"
      priority      = 1000
      source_ranges = [var.proxy_subnet_cidr]
      allow_list = [
        {
          protocol = "tcp"
          ports    = ["443", "80"]
        }
      ]
    },
    {
      name          = "${var.network_name}-allow-iap-ssh"
      description   = "Allow SSH via Google Cloud Identity-Aware Proxy (IAP)"
      direction     = "INGRESS"
      priority      = 1000
      source_ranges = ["35.235.240.0/20"]
      target_tags   = ["psc-client"]
      allow_list = [
        {
          protocol = "tcp"
          ports    = ["22"]
        }
      ]
    }
  ]
}

# ------------------------------------------------------------------------------
# 2. PSC NETWORK ENDPOINT GROUP (modules/network_endpoint_groups/psc_neg)
# ------------------------------------------------------------------------------
module "psc_neg" {
  source = "./modules/network_endpoint_groups/psc_neg"

  type               = "REGIONAL"
  neg_type           = "PRIVATE_SERVICE_CONNECT"
  neg_name           = "${var.name_prefix}-psc-neg"
  description        = "PSC NEG targeting ${var.psc_target_service}"
  location           = var.region
  psc_target_service = var.psc_target_service
}

# ------------------------------------------------------------------------------
# 3. REGIONAL SSL CERTIFICATE (Required for INTERNAL LB with enable_ssl = true)
# ------------------------------------------------------------------------------
resource "tls_private_key" "self_signed" {
  count     = var.ssl_certificate == null ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "self_signed" {
  count           = var.ssl_certificate == null ? 1 : 0
  private_key_pem = tls_private_key.self_signed[0].private_key_pem

  subject {
    common_name  = var.custom_domain
    organization = "Internal Enterprise Services"
  }

  validity_period_hours = 8760

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]

  dns_names = [var.custom_domain]
}

resource "google_compute_region_ssl_certificate" "this" {
  name_prefix = "${var.name_prefix}-cert-"
  project     = var.project_id
  region      = var.region
  description = "SSL Certificate for ${var.name_prefix} Internal Load Balancer"
  certificate = var.ssl_certificate != null ? var.ssl_certificate : tls_self_signed_cert.self_signed[0].cert_pem
  private_key = var.ssl_private_key != null ? var.ssl_private_key : tls_private_key.self_signed[0].private_key_pem

  lifecycle {
    create_before_destroy = true
  }
}

# ------------------------------------------------------------------------------
# 4. REGIONAL INTERNAL APPLICATION LOAD BALANCER (modules/lb)
# ------------------------------------------------------------------------------
module "lb" {
  source = "./modules/lb"

  project_id         = var.project_id
  name               = var.name_prefix
  load_balancer_type = "INTERNAL"
  region             = var.region
  network            = module.vpc.vpc_id
  subnetwork         = module.vpc.subnet_ids["${var.network_name}-workload-subnet"]

  # Proxy-only subnet is already created by module.vpc
  create_proxy_only_subnet = false
  create_static_ip         = true

  # HTTPS listener configuration
  enable_http                = false
  enable_ssl                 = true
  managed_ssl_certificate    = false
  ssl_certificate_ids        = [google_compute_region_ssl_certificate.this.id]
  ssl_policy_profile         = "RESTRICTED"
  ssl_policy_min_tls_version = "TLS_1_2"

  # Cloud Armor is not supported on INTERNAL LBs in modules/lb
  enable_cloud_armor = false
  enable_logging     = true

  backends = {
    psc-api = {
      description       = "PSC NEG backend for ${var.psc_target_service}"
      protocol          = "HTTPS"
      is_default        = true
      enable_cdn        = false
      is_serverless_neg = true
      log_sample_rate   = 1.0
      groups = [
        {
          group           = module.psc_neg.id
          capacity_scaler = 1.0
        }
      ]
    }
  }

  depends_on = [module.vpc]
}

# ------------------------------------------------------------------------------
# 5. CLOUD DNS PRIVATE MANAGED ZONE & RECORD SET
# ------------------------------------------------------------------------------
resource "google_dns_managed_zone" "private_zone" {
  name        = var.dns_zone_name
  project     = var.project_id
  dns_name    = "${var.dns_domain}."
  description = "Private DNS zone for custom domain mapping to PSC Google API ILB"
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = module.vpc.vpc_id
    }
  }
}

resource "google_dns_record_set" "custom_domain_record" {
  name         = "${var.custom_domain}."
  project      = var.project_id
  managed_zone = google_dns_managed_zone.private_zone.name
  type         = "A"
  ttl          = 300
  rrdatas      = [module.lb.lb_ip_address]
}

# ------------------------------------------------------------------------------
# 6. OPTIONAL VERIFICATION CLIENT VM
# ------------------------------------------------------------------------------
resource "google_compute_instance" "client_vm" {
  count        = var.enable_client_vm ? 1 : 0
  name         = "${var.name_prefix}-test-client"
  machine_type = "e2-medium"
  zone         = var.zone
  tags         = ["psc-client"]

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
    }
  }

  network_interface {
    network    = module.vpc.vpc_id
    subnetwork = module.vpc.subnet_ids["${var.network_name}-workload-subnet"]
  }

  service_account {
    scopes = ["cloud-platform"]
  }

  metadata_startup_script = <<-EOT
    #!/bin/bash
    apt-get update && apt-get install -y curl dnsutils jq
  EOT
}
