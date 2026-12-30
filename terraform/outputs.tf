output "vpc_id" {
  value       = module.vpc.vpc_id
  description = "The ID of the consumer VPC network."
}

output "workload_subnet_id" {
  value       = module.vpc.subnet_ids["${var.network_name}-workload-subnet"]
  description = "The ID of the workload subnet."
}

output "proxy_subnet_id" {
  value       = module.vpc.subnet_ids["${var.network_name}-proxy-subnet"]
  description = "The ID of the regional proxy-only subnet."
}

output "load_balancer_ip" {
  value       = module.lb.lb_ip_address
  description = "The internal IP address reserved for the Internal Application Load Balancer."
}

output "psc_api_endpoints" {
  value = {
    for k, v in local.psc_targets : k => {
      custom_url     = "https://${v.custom_domain}"
      target_service = v.target_service
      psc_neg_id     = module.psc_neg[k].id
    }
  }
  description = "Map of configured Google APIs (Cloud Storage, BigQuery, Vertex AI) with their custom HTTPS URLs, regional PSC targets, and PSC NEG IDs."
}

output "test_client_ssh_command" {
  value       = var.enable_client_vm ? "gcloud compute ssh ${var.name_prefix}-test-client --zone=${var.zone} --tunnel-through-iap" : null
  description = "Command to SSH into the test VM through Identity-Aware Proxy."
}

output "verification_command" {
  value       = var.enable_client_vm ? "/usr/local/bin/test-psc-apis.sh" : null
  description = "Verification script installed on the test VM to validate DNS resolution and Cloud Storage, BigQuery, and Vertex AI connectivity over PSC."
}
