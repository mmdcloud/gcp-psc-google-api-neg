# ==============================================================================
# Project & Location
# ==============================================================================
project_id  = "encoded-alpha-457108-e8"
region      = "us-central1"
zone        = "us-central1-a"
name_prefix = "psc-api"

labels = {
  environment = "production"
  managed_by  = "terraform"
  purpose     = "psc-google-apis"
}

# ==============================================================================
# VPC & Networking
# ==============================================================================
network_name         = "psc-neg-vpc"
vpc_routing_mode     = "REGIONAL"
workload_subnet_cidr = "10.0.1.0/24"
proxy_subnet_cidr    = "10.0.128.0/24"

allowed_client_ip_ranges = [
  "10.0.0.0/8",
  "172.16.0.0/12",
  "192.168.0.0/16",
]

# ==============================================================================
# PSC Google API Targets (Cloud Storage, BigQuery, Vertex AI)
# ==============================================================================
psc_apis = {
  storage = {
    target_service = "storage.us-central1.rep.googleapis.com"
    is_default     = true
  }
  bigquery = {
    target_service = "bigquery.us-central1.rep.googleapis.com"
  }
  aiplatform = {
    target_service = "us-central1-aiplatform.googleapis.com"
  }
}

# ==============================================================================
# Internal Load Balancer, TLS & Logging
# ==============================================================================
allow_global_access        = false
ssl_policy_profile         = "RESTRICTED"
ssl_policy_min_tls_version = "TLS_1_2"
enable_lb_logging          = true
lb_log_sample_rate         = 1.0

# ==============================================================================
# Cloud DNS
# ==============================================================================
dns_zone_name  = "internal-example-zone"
dns_domain     = "internal.example.com"
dns_record_ttl = 300

# ==============================================================================
# Verification Client VM
# ==============================================================================
enable_client_vm       = true
client_vm_machine_type = "e2-medium"
client_vm_image        = "debian-cloud/debian-12"
client_vm_tags         = ["psc-client"]
