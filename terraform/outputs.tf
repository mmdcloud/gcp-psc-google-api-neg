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
  description = "The internal IP address reserved for the Application Load Balancer."
}

output "custom_domain_url" {
  value       = "https://${var.custom_domain}"
  description = "The custom HTTPS endpoint for clients to connect to the Google API."
}

output "psc_target_service" {
  value       = var.psc_target_service
  description = "The Google API target endpoint configured on the PSC NEG."
}

output "psc_neg_id" {
  value       = module.psc_neg.id
  description = "The resource ID of the PSC Network Endpoint Group."
}

output "psc_neg_name" {
  value       = module.psc_neg.name
  description = "The name of the PSC Network Endpoint Group."
}

output "test_client_ssh_command" {
  value       = var.enable_client_vm ? "gcloud compute ssh ${var.name_prefix}-test-client --zone=${var.zone} --tunnel-through-iap" : null
  description = "Command to SSH into the test VM through Identity-Aware Proxy."
}

output "curl_verification_command" {
  value       = "curl -vk https://${var.custom_domain}"
  description = "Example curl command to run inside a VPC client to verify PSC NEG backend connectivity."
}
