# ==============================================================================
# Project & Location
# ==============================================================================

variable "project_id" {
  type        = string
  description = "The Google Cloud Project ID."
  default     = "encoded-alpha-457108-e8"
}

variable "region" {
  type        = string
  description = "The GCP region for regional resources, PSC NEGs, and the Internal Application Load Balancer."
  default     = "us-central1"
}

variable "zone" {
  type        = string
  description = "The GCP zone for the optional verification client VM."
  default     = "us-central1-a"
}

variable "name_prefix" {
  type        = string
  description = "Naming prefix applied to all resources."
  default     = "psc-api"
}

variable "labels" {
  type        = map(string)
  description = "Common labels applied to supported resources."
  default     = {}
}

# ==============================================================================
# VPC & Networking
# ==============================================================================

variable "network_name" {
  type        = string
  description = "Name of the VPC network."
  default     = "psc-neg-vpc"
}

variable "vpc_routing_mode" {
  type        = string
  description = "VPC dynamic routing mode ('REGIONAL' or 'GLOBAL')."
  default     = "REGIONAL"

  validation {
    condition     = contains(["REGIONAL", "GLOBAL"], var.vpc_routing_mode)
    error_message = "vpc_routing_mode must be either 'REGIONAL' or 'GLOBAL'."
  }
}

variable "workload_subnet_cidr" {
  type        = string
  description = "CIDR block for the client workload subnet."
  default     = "10.0.1.0/24"
}

variable "proxy_subnet_cidr" {
  type        = string
  description = "CIDR block for the proxy-only subnet required by Envoy-based Internal Application Load Balancers. Must be at least /26."
  default     = "10.0.128.0/24"
}

variable "allowed_client_ip_ranges" {
  type        = list(string)
  description = "List of internal client CIDR ranges allowed to reach the Internal Load Balancer on port 443."
  default     = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
}

# ==============================================================================
# PSC Google API Targets
# ==============================================================================

variable "psc_apis" {
  type = map(object({
    target_service = string
    is_default     = optional(bool, false)
  }))
  description = "Map of Google APIs to expose via PSC NEGs and the Internal Application Load Balancer. Each key becomes a subdomain under dns_domain."
  default = {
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
}

# ==============================================================================
# Internal Load Balancer, TLS & Logging
# ==============================================================================

variable "allow_global_access" {
  type        = bool
  description = "Whether clients from any GCP region can reach the Internal Application Load Balancer."
  default     = false
}

variable "ssl_policy_profile" {
  type        = string
  description = "SSL policy profile ('COMPATIBLE', 'MODERN', 'RESTRICTED', or 'CUSTOM')."
  default     = "RESTRICTED"
}

variable "ssl_policy_min_tls_version" {
  type        = string
  description = "Minimum TLS version for the SSL policy ('TLS_1_0', 'TLS_1_1', or 'TLS_1_2')."
  default     = "TLS_1_2"
}

variable "ssl_certificate" {
  type        = string
  description = "Custom SSL Certificate in PEM format. If left null, a self-signed certificate covering all psc_apis domains will be generated."
  default     = null
}

variable "ssl_private_key" {
  type        = string
  description = "Custom SSL Private Key in PEM format corresponding to ssl_certificate. If left null, an auto-generated private key will be used."
  default     = null
  sensitive   = true
}

variable "enable_lb_logging" {
  type        = bool
  description = "Whether to enable HTTP request access logging on the load balancer backend services."
  default     = true
}

variable "lb_log_sample_rate" {
  type        = number
  description = "Sample rate (0.0 to 1.0) for load balancer backend access logs."
  default     = 1.0

  validation {
    condition     = var.lb_log_sample_rate >= 0.0 && var.lb_log_sample_rate <= 1.0
    error_message = "lb_log_sample_rate must be between 0.0 and 1.0."
  }
}

# ==============================================================================
# Cloud DNS
# ==============================================================================

variable "dns_zone_name" {
  type        = string
  description = "Name of the Cloud DNS private managed zone."
  default     = "internal-example-zone"
}

variable "dns_domain" {
  type        = string
  description = "The DNS domain name for the private zone (without trailing dot)."
  default     = "internal.example.com"
}

variable "dns_record_ttl" {
  type        = number
  description = "TTL in seconds for the private Cloud DNS A records."
  default     = 300
}

# ==============================================================================
# Verification Client VM
# ==============================================================================

variable "enable_client_vm" {
  type        = bool
  description = "Whether to provision a private test VM instance with a verification script to test Storage, BigQuery, and Vertex AI over PSC."
  default     = true
}

variable "client_vm_machine_type" {
  type        = string
  description = "Machine type for the verification client VM."
  default     = "e2-medium"
}

variable "client_vm_image" {
  type        = string
  description = "Boot disk image for the verification client VM."
  default     = "debian-cloud/debian-12"
}

variable "client_vm_tags" {
  type        = list(string)
  description = "Network tags applied to the verification client VM."
  default     = ["psc-client"]
}
