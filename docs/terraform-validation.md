# Infrastructure validation

The existing VPC, EKS managed node group, and RDS PostgreSQL architecture is retained. Its Terraform configuration describes a future AWS deployment; no AWS deployment is required for local verification.

## Changes

- S3 backend bucket, key and region are supplied explicitly per environment rather than hardcoded to the original production state key. The example `terraform/backend.tfbackend.example` uses a placeholder bucket and staging key. Production must use a separate backend configuration with a different state key.
- S3 native state locking replaces the deprecated DynamoDB locking setting; this requires Terraform 1.10 or newer. Existing CI already pins Terraform 1.17.2.
- The RDS subnet group includes the environment in its name, avoiding staging/production naming collisions in the same account and region.
- Local backend configuration and variable-value files are ignored by Git.

## Run validation (PowerShell)

From the repository root with Docker Desktop running:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\terraform-check.ps1
```

The runner uses the same Terraform version and checks as CI (`fmt -check`, `init -backend=false -input=false`, `validate`). It copies only `.tf` source files into disposable container storage. Module and provider downloads require internet access; no AWS credentials, state bucket, `plan`, `apply`, or `destroy` are used. Docker may retain the downloaded image. A successful result verifies configuration syntax and provider/module schema consistency, not AWS resource availability or deployment success.

## Before any real deployment

- Confirm AWS account authorization, budget, regional availability and support of the pinned EKS and RDS engine versions. EKS, nodes, NAT gateways and RDS can incur charges. Do not assume the infrastructure is free-tier eligible.
- Provision an account-owned S3 backend bucket with versioning, encryption and restricted permissions. Configure a separate state key for staging and production and permissions for S3 lock files. See [S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3).
- Supply credentials through approved AWS authentication and the database password through `TF_VAR_db_password`, not source files or command history. Terraform state can contain secrets even when outputs are marked sensitive.
- Before changing an existing deployed backend or subnet-group name, review the existing state, make a protected state backup, and plan migration or resource changes. Do not blindly reconfigure or apply over existing infrastructure.
- The remaining Redis and ingress setup, access controls, cost review, and actual cloud plan/deployment must be addressed before deployment. They are intentionally deferred in this local project milestone.

## Verification status

Live validation completed on 2026-12-30 with Terraform 1.17.2 in Docker. Formatting, backend-free initialization and validation all passed. The resolved module versions were EKS 20.37.2 and VPC 5.21.0; the AWS provider resolved to 5.100.0. The generated provider lock file remained in disposable container storage, so these are recorded resolutions, not pinned dependencies. No cloud resources were created or modified, and no cloud plan was run.
