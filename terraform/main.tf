locals {
  psc_targets = {
    for k, v in var.psc_apis : k => {
      custom_domain  = "${k}.${var.dns_domain}"
      target_service = v.target_service
      is_default     = v.is_default
    }
  }
  custom_domains = [for k, v in local.psc_targets : v.custom_domain]
}

# ------------------------------------------------------------------------------
# 1. VPC CONFIGURATION (modules/vpc)
# ------------------------------------------------------------------------------
module "vpc" {
  source = "./modules/vpc"

  vpc_name                = var.network_name
  auto_create_subnetworks = false
  routing_mode            = var.vpc_routing_mode

  subnets = [
    {
      name                     = "${var.network_name}-workload-subnet"
      ip_cidr_range            = var.workload_subnet_cidr
      region                   = var.region
      description              = "Subnet for client workloads and Internal Load Balancer VIP"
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

  firewall_data = concat(
    [
      {
        name          = "${var.network_name}-allow-client-to-ilb"
        description   = "Allow internal clients to access the Internal Load Balancer on port 443"
        direction     = "INGRESS"
        priority      = 1000
        source_ranges = var.allowed_client_ip_ranges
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
            ports    = ["443"]
          }
        ]
      }
    ],
    var.enable_client_vm ? [
      {
        name          = "${var.network_name}-allow-iap-ssh"
        description   = "Allow SSH via Google Cloud Identity-Aware Proxy (IAP) to test client VM"
        direction     = "INGRESS"
        priority      = 1000
        source_ranges = ["35.235.240.0/20"]
        target_tags   = var.client_vm_tags
        allow_list = [
          {
            protocol = "tcp"
            ports    = ["22"]
          }
        ]
      }
    ] : []
  )
}

# ------------------------------------------------------------------------------
# 2. PSC NETWORK ENDPOINT GROUPS (modules/network_endpoint_groups/psc_neg)
#    One regional PSC NEG per Google API: Cloud Storage, BigQuery, Vertex AI
# ------------------------------------------------------------------------------
module "psc_neg" {
  source   = "./modules/network_endpoint_groups/psc_neg"
  for_each = local.psc_targets

  type               = "REGIONAL"
  neg_type           = "PRIVATE_SERVICE_CONNECT"
  neg_name           = "${var.name_prefix}-${each.key}-psc-neg"
  description        = "PSC NEG targeting ${each.value.target_service}"
  location           = var.region
  psc_target_service = each.value.target_service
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
    common_name  = "*.${var.dns_domain}"
    organization = "Internal Enterprise Services"
  }

  validity_period_hours = 8760

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]

  dns_names = local.custom_domains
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
#    HTTPS frontend (port 443) -> HTTPS backend to Google API PSC NEGs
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
  ssl_policy_profile         = var.ssl_policy_profile
  ssl_policy_min_tls_version = var.ssl_policy_min_tls_version
  allow_global_access        = var.allow_global_access
  labels                     = var.labels

  # Cloud Armor is not supported on INTERNAL LBs in modules/lb
  enable_cloud_armor = false
  enable_logging     = var.enable_lb_logging

  backends = {
    for k, v in local.psc_targets : k => {
      description       = "PSC NEG backend for ${v.target_service}"
      protocol          = "HTTPS"
      is_default        = v.is_default
      enable_cdn        = false
      is_serverless_neg = true
      host_patterns     = [v.custom_domain]
      host_rewrite      = v.target_service
      log_sample_rate   = var.lb_log_sample_rate
      groups = [
        {
          group           = module.psc_neg[k].id
          capacity_scaler = 1.0
        }
      ]
    }
  }

  depends_on = [module.vpc]
}

# ------------------------------------------------------------------------------
# 5. CLOUD DNS PRIVATE MANAGED ZONE & RECORD SETS (modules/cloud-dns)
# ------------------------------------------------------------------------------
module "cloud_dns" {
  source = "./modules/cloud-dns"

  project_id                         = var.project_id
  name                               = var.dns_zone_name
  domain                             = "${var.dns_domain}."
  description                        = "Private DNS zone mapping custom Google API domains to the PSC ILB"
  type                               = "private"
  labels                             = var.labels
  private_visibility_config_networks = [module.vpc.vpc_id]

  recordsets = [
    for k, v in local.psc_targets : {
      name    = v.custom_domain
      type    = "A"
      ttl     = var.dns_record_ttl
      records = [module.lb.lb_ip_address]
    }
  ]
}

# ------------------------------------------------------------------------------
# 6. TEST CLIENT SERVICE ACCOUNT & VERIFICATION VM (modules/compute)
# ------------------------------------------------------------------------------
resource "google_service_account" "client_sa" {
  count        = var.enable_client_vm ? 1 : 0
  project      = var.project_id
  account_id   = "${var.name_prefix}-client-sa"
  display_name = "PSC API Test Client Service Account"
}

resource "google_project_iam_member" "client_sa_roles" {
  for_each = var.enable_client_vm ? toset([
    "roles/viewer",
    "roles/aiplatform.user",
  ]) : toset([])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.client_sa[0].email}"
}

module "client_vm" {
  source = "./modules/compute"
  count  = var.enable_client_vm ? 1 : 0

  project_id          = var.project_id
  name                = "${var.name_prefix}-test-client"
  machine_type        = var.client_vm_machine_type
  zone                = var.zone
  tags                = var.client_vm_tags
  labels              = var.labels
  deletion_protection = false

  boot_disk = {
    image = var.client_vm_image
  }

  network_interfaces = [
    {
      network    = module.vpc.vpc_id
      subnetwork = module.vpc.subnet_ids["${var.network_name}-workload-subnet"]
    }
  ]

  service_account = {
    email  = google_service_account.client_sa[0].email
    scopes = ["cloud-platform"]
  }

  metadata_startup_script = <<-EOT
    #!/bin/bash
    set -euo pipefail

    echo '${base64encode(var.ssl_certificate != null ? var.ssl_certificate : tls_self_signed_cert.self_signed[0].cert_pem)}' | base64 -d > /usr/local/share/ca-certificates/psc-ilb.crt
    update-ca-certificates

    echo '${base64encode(<<-SCRIPT
      #!/bin/bash
      set -euo pipefail

      PROJECT_ID="${var.project_id}"
      REGION="${var.region}"
      ILB_IP="${module.lb.lb_ip_address}"

      TOKEN=$(curl -sf -H "Metadata-Flavor: Google" \
        "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
        | python3 -c "import sys, json; print(json.load(sys.stdin)['access_token'])")

      echo "=== 1. DNS Resolution Check (Expected ILB IP: $ILB_IP) ==="
      for domain in ${join(" ", local.custom_domains)}; do
        resolved=$(getent ahostsv4 "$domain" | awk '{print $1; exit}' || true)
        echo "  $domain -> $${resolved:-FAILED}"
      done

      echo ""
      echo "=== 2. Cloud Storage API via PSC NEG ==="
      curl -sS -o /dev/null -w "  HTTP %%{http_code} (Storage: https://storage.${var.dns_domain})\n" \
        -H "Authorization: Bearer $TOKEN" \
        "https://storage.${var.dns_domain}/storage/v1/b?project=$PROJECT_ID"

      echo ""
      echo "=== 3. BigQuery API via PSC NEG ==="
      curl -sS -o /dev/null -w "  HTTP %%{http_code} (BigQuery: https://bigquery.${var.dns_domain})\n" \
        -H "Authorization: Bearer $TOKEN" \
        "https://bigquery.${var.dns_domain}/bigquery/v2/projects/$PROJECT_ID/datasets"

      echo ""
      echo "=== 4. Vertex AI API via PSC NEG ==="
      curl -sS -o /dev/null -w "  HTTP %%{http_code} (Vertex AI: https://aiplatform.${var.dns_domain})\n" \
        -H "Authorization: Bearer $TOKEN" \
        "https://aiplatform.${var.dns_domain}/v1/projects/$PROJECT_ID/locations/$REGION/endpoints"
    SCRIPT
)}' | base64 -d > /usr/local/bin/test-psc-apis.sh
    chmod +x /usr/local/bin/test-psc-apis.sh
  EOT
}
