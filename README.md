# GCP Private Service Connect (PSC) NEG for Google APIs

Production-grade, modular Terraform configuration demonstrating private access to **regional Google Cloud APIs** (**Cloud Storage**, **BigQuery**, and **Vertex AI**) using **Private Service Connect Network Endpoint Groups (PSC NEGs)** fronted by a **Regional Internal Application Load Balancer (`INTERNAL_MANAGED`)**.

---

## Architecture

```mermaid
flowchart TD
    VM["Private Client VM (psc-api-test-client)\nNo External IP · No Cloud NAT\nIAP SSH Only · Least-Privilege SA"]
    DNS["Private Cloud DNS Zone (internal.example.com.)\nstorage.internal.example.com -> 10.0.1.2\nbigquery.internal.example.com -> 10.0.1.2\naiplatform.internal.example.com -> 10.0.1.2"]
    ILB["Regional Internal Application Load Balancer (10.0.1.2:443)\nEnvoy Proxy-Only Subnet (10.0.128.0/24)\nTLS 1.2+ (RESTRICTED SSL Policy)"]
    URLMap["URL Map Host Routing & Host Header Rewrite\nstorage.internal.example.com -> storage.us-central1.rep.googleapis.com\nbigquery.internal.example.com -> bigquery.us-central1.rep.googleapis.com\naiplatform.internal.example.com -> us-central1-aiplatform.googleapis.com"]
    NEG_GCS["PSC NEG: storage"]
    NEG_BQ["PSC NEG: bigquery"]
    NEG_AI["PSC NEG: aiplatform"]
    API_GCS["Cloud Storage API\n(storage.us-central1.rep.googleapis.com)"]
    API_BQ["BigQuery API\n(bigquery.us-central1.rep.googleapis.com)"]
    API_AI["Vertex AI API\n(us-central1-aiplatform.googleapis.com)"]

    VM -->|1. DNS Lookup| DNS
    VM -->|2. HTTPS :443| ILB
    ILB --> URLMap
    URLMap --> NEG_GCS --> API_GCS
    URLMap --> NEG_BQ --> API_BQ
    URLMap --> NEG_AI --> API_AI
```

---

## Key Capabilities

- **Regional PSC NEGs for Google APIs**: Isolates API traffic to `us-central1` over Google's private network backbone without traversing the public internet.
- **Custom Internal Domains & TLS Termination**: Clients connect to `*.internal.example.com` over `HTTPS` (`TLS 1.2+`, `RESTRICTED` SSL policy). Note that Cloud Storage and BigQuery require HTTPS (`sslRequired`) on the client-to-LB leg.
- **Transparent Host Header Rewriting**: The Load Balancer URL map routes by `Host` header and rewrites it (`host_rewrite`) to the target regional Google API hostname.
- **Zero-Internet Verification Client**: Provisions a private Compute Engine VM (`psc-api-test-client`) with no external IP, no Cloud NAT, IAP-only SSH access, and a least-privilege service account (`roles/viewer` + `roles/aiplatform.user`).
- **Centralized Observability**: Enables 100% HTTP request access logging (`lb_log_sample_rate = 1.0`) on the Load Balancer backend services.
- **Reusable Terraform Modules**: Separates networking, PSC NEGs, Load Balancer, Cloud DNS, and Compute into dedicated modules.

---

## Exposed Google API Endpoints

| Service | Custom Internal URL | Regional PSC Target Service |
| :--- | :--- | :--- |
| **Cloud Storage** | `https://storage.internal.example.com` | `storage.us-central1.rep.googleapis.com` |
| **BigQuery** | `https://bigquery.internal.example.com` | `bigquery.us-central1.rep.googleapis.com` |
| **Vertex AI** | `https://aiplatform.internal.example.com` | `us-central1-aiplatform.googleapis.com` |

---

## Repository Structure

```text
.
├── README.md
├── screenshots/
└── terraform/
    ├── main.tf                                   # Root module composition
    ├── variables.tf                              # Root input variables & validations
    ├── outputs.tf                                # VIP, endpoints, SSH & test command outputs
    ├── provider.tf                               # Terraform >= 1.5.0, google & tls providers
    ├── terraform.tfvars                          # Active environment configuration
    ├── terraform.tfvars.example                  # Example variables template
    └── modules/
        ├── vpc/                                  # VPC, workload & proxy-only subnets, firewalls
        ├── network_endpoint_groups/psc_neg/      # Regional PRIVATE_SERVICE_CONNECT NEG
        ├── lb/                                   # Regional Internal ALB with host_rewrite
        ├── cloud-dns/                            # Private Cloud DNS managed zone & A records
        └── compute/                              # Verification client VM
```

---

## Prerequisites

1. **Authenticate with Google Cloud**:
   ```bash
   gcloud auth application-default login
   gcloud config set project encoded-alpha-457108-e8
   ```

2. **Enable required Google Cloud APIs**:
   ```bash
   gcloud services enable \
     compute.googleapis.com \
     dns.googleapis.com \
     iam.googleapis.com \
     storage.googleapis.com \
     bigquery.googleapis.com \
     aiplatform.googleapis.com
   ```

---

## Deployment

```bash
cd terraform
terraform init
terraform plan
terraform apply
```

Inspect the generated endpoints and helper commands:
```bash
terraform output
```

---

## Verification & Results

1. **Connect to the private test VM via Identity-Aware Proxy (IAP)**:
   ```bash
   gcloud compute ssh psc-api-test-client --zone=us-central1-a --tunnel-through-iap
   ```

2. **Run the offline verification script** (uses pre-installed `curl`, `python3`, and `getent` — no internet access required):
   ```bash
   /usr/local/bin/test-psc-apis.sh
   ```

### Screenshots

#### 1. Terraform Apply & Outputs
![Terraform apply outputs](screenshots/Screenshot%20from%202026-12-30%2019-33-13.png)

#### 2. Private Verification VM (No External IP)
![Compute Engine private VM](screenshots/Screenshot%20from%202026-12-30%2019-35-01.png)

#### 3. IAP Tunnel SSH Session
![IAP SSH connection to test VM](screenshots/Screenshot%20from%202026-12-30%2019-45-38.png)

#### 4. End-to-End Verification (`HTTP 200` for Storage, BigQuery, and Vertex AI)
![Verification script output](screenshots/Screenshot%20from%202026-12-30%2020-45-10.png)

---

## Key Configuration Variables

| Variable | Description | Default |
| :--- | :--- | :--- |
| `project_id` | GCP Project ID | `encoded-alpha-457108-e8` |
| `region` | Region for PSC NEGs and Internal ALB | `us-central1` |
| `zone` | Zone for the verification client VM | `us-central1-a` |
| `network_name` | VPC network name | `psc-neg-vpc` |
| `workload_subnet_cidr` | Workload & ILB VIP subnet CIDR (PGA enabled) | `10.0.1.0/24` |
| `proxy_subnet_cidr` | Envoy proxy-only subnet CIDR (`REGIONAL_MANAGED_PROXY`) | `10.0.128.0/24` |
| `dns_domain` | Base private DNS domain | `internal.example.com` |
| `psc_apis` | Map of Google APIs and regional PSC target hostnames | `storage`, `bigquery`, `aiplatform` |
| `ssl_policy_profile` | Regional SSL policy profile | `RESTRICTED` |
| `ssl_policy_min_tls_version` | Minimum TLS version | `TLS_1_2` |
| `enable_lb_logging` | Enable backend HTTP access logging | `true` |
| `enable_client_vm` | Provision private verification VM | `true` |

---

## Cleanup

```bash
cd terraform
terraform destroy
```
