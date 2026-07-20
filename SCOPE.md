# terraform-aws-rds-proxy — SCOPE

Composite module for a secure-by-default Amazon RDS Proxy. It owns the proxy, its
default target group (connection-pool tuning), the registered targets (RDS
instance or Aurora cluster), and any additional read/write proxy endpoints, so a
single module call produces a TLS-required, IAM-aware connection pooler aligned
with the Casey's (NPI / GLBA / FCA) baseline.

- **Module type:** Composite
- **Primary resource (keystone):** `aws_db_proxy.this`

## In-scope resources

The module manages **all** of the following (allow-list):

- `aws_db_proxy` — keystone
- `aws_db_proxy_default_target_group` — connection-pool config (max connections, borrow timeout, init query)
- `aws_db_proxy_target` — registers the backing RDS instance or Aurora cluster
- `aws_db_proxy_endpoint` — optional additional read-only / read-write endpoints

## Out-of-scope resources (consumed by reference)

Referenced by `arn`/`id`, never created here:

- Secrets Manager secret(s) holding DB credentials — `auth[*].secret_arn` (from `terraform-aws-secrets-manager`)
- IAM role the proxy assumes to read the secret — `role_arn` (from `terraform-aws-iam-role`)
- VPC subnets — `vpc_subnet_ids` (from `terraform-aws-vpc`)
- Security groups — `vpc_security_group_ids` (from `terraform-aws-security-group`)
- Backing database — `db_instance_identifier` / `db_cluster_identifier` (from `terraform-aws-rds` / `terraform-aws-rds-aurora`)
- KMS key encrypting the secret — by reference via the secret (from `terraform-aws-kms`)

## Consumes

| Input | Type | Source module |
|---|---|---|
| `auth[*].secret_arn` | `string` (Secrets Manager secret ARN) | `terraform-aws-secrets-manager` |
| `role_arn` | `string` (IAM role ARN) | `terraform-aws-iam-role` |
| `vpc_subnet_ids` | `list(string)` | `terraform-aws-vpc` |
| `vpc_security_group_ids` | `list(string)` | `terraform-aws-security-group` |
| `db_instance_identifier` | `string` (optional) | `terraform-aws-rds` |
| `db_cluster_identifier` | `string` (optional) | `terraform-aws-rds-aurora` |

## Required IAM permissions

Least-privilege actions the Terraform identity needs:

| Action | Required for |
|---|---|
| `rds:CreateDBProxy`, `rds:DeleteDBProxy`, `rds:ModifyDBProxy`, `rds:DescribeDBProxies` | Proxy lifecycle |
| `rds:ModifyDBProxyTargetGroup`, `rds:DescribeDBProxyTargetGroups` | Default target group config |
| `rds:RegisterDBProxyTargets`, `rds:DeregisterDBProxyTargets`, `rds:DescribeDBProxyTargets` | Target registration |
| `rds:CreateDBProxyEndpoint`, `rds:DeleteDBProxyEndpoint`, `rds:DescribeDBProxyEndpoints` | Extra endpoints |
| `rds:AddTagsToResource`, `rds:RemoveTagsFromResource`, `rds:ListTagsForResource` | Tagging |
| `ec2:CreateNetworkInterface`, `ec2:DeleteNetworkInterface`, `ec2:DescribeNetworkInterfaces` | ENIs the proxy plants in the subnets |
| `iam:PassRole` (Terraform identity) | **Pass the proxy's IAM role** (`role_arn`, trusts `rds.amazonaws.com`) so the proxy can read the secret |
| `secretsmanager:GetSecretValue`, `secretsmanager:DescribeSecret` (proxy role, runtime) | The proxy role reads the credential secret on each `auth[*].secret_arn` |
| `kms:Decrypt` (proxy role, runtime) | When the secret is encrypted with a CMK |

`iam:PassRole` on `role_arn` (Terraform identity) and `secretsmanager:GetSecretValue`
on each `secret_arn` (the **proxy role**, at runtime) are the two critical permissions.
Note the split: `secretsmanager:GetSecretValue` and `kms:Decrypt` belong to the IAM role
the proxy assumes, **not** to the Terraform deploy identity, which only needs `iam:PassRole`.

## AWS Prerequisites

- **No dedicated service-linked role** for RDS Proxy; it uses the caller-supplied `role_arn`.
- **Proxy IAM role:** an IAM role trusting `rds.amazonaws.com` with permission to `secretsmanager:GetSecretValue` (and `kms:Decrypt` if the secret uses a CMK) on each credential secret. Wire from `terraform-aws-iam-role`.
- **Credential secret:** a Secrets Manager secret in the `{username, password}` JSON shape per database user. Wire from `terraform-aws-secrets-manager`.
- **Backing database:** the RDS instance or Aurora cluster must already exist and be in the same VPC; register it as a target.
- **Networking:** the proxy needs subnets in at least two AZs and a security group permitting the DB port from clients. The proxy plants **ENIs** into those subnets; use AZs that support DB proxies or expect perpetual plan drift.
- **Region model:** provider inheritance only — **no `region` variable**. RDS Proxy is a **regional** service; **no us-east-1 global-service constraint** applies (CloudFront/WAF/ACM rules do not apply).
- **Quotas:** default soft limit of 20 proxies per Region (raisable via Service Quotas), with per-proxy limits on target groups, endpoints, and registered targets.

## Emits

| Output | Description | Consumed by |
|---|---|---|
| `id` | Proxy id (name) | references |
| `arn` | Proxy ARN — cross-resource reference type | IAM policies, monitoring |
| `name` | Proxy name | CLI / console |
| `endpoint` | Default proxy endpoint host | application connection string |
| `engine_family` | Engine family the proxy speaks | wiring / validation |
| `proxy_endpoints` | Map of additional endpoint names → host | read/write splitting |
| `proxy_endpoint_arns` / `proxy_endpoint_ids` | Maps of extra endpoint key → ARN / id | references |
| `default_target_group_arn` / `default_target_group_name` | Default target group | references |
| `target` | Registered backing target (endpoint/port/rds_resource_id/type) or `null` | monitoring, DR tooling |
| `tags_all` | All tags incl. provider `default_tags` | governance/audit |

## Provider gotchas

- **FORCE-NEW fields:** `name`, `engine_family`, and `vpc_subnet_ids` changes recreate the proxy.
- **TLS is required by default** (`require_tls = true`) — clients must connect over TLS; the secure default.
- **`auth` block** ties each DB user to a secret; the `iam_auth` sub-field controls whether clients authenticate to the proxy via IAM tokens. At least one auth entry is required.
- **Target registration races:** the proxy and the backing DB must both be available; register the target after the DB is healthy (eventual consistency) or hit transient `DBProxyTargetNotFound` / `InvalidDBInstanceState`.
- **Instance vs cluster mutually exclusive:** set only one of `db_instance_identifier` / `db_cluster_identifier` (enforced by validation). `READ_ONLY` endpoints require an Aurora **cluster** target.
- **Destroy ordering / ENIs:** Terraform tears down extra endpoints → target → proxy; the proxy then releases its ENIs from your subnets asynchronously. A subnet/SG with proxy-owned ENIs still attached can briefly resist deletion until RDS reclaims them.
- **`replace_triggered_by`:** the default target group and target registration track `aws_db_proxy.this.id`, so a proxy replacement (e.g. `engine_family` change) cleanly re-creates them.
- **`tags` vs `tags_all`.** Resource tags win over provider `default_tags`; `default_tags` is the caller's concern.
- **`arn` is the cross-resource reference type.** Proxy id is the name; ARN is `arn:aws:rds:<region>:<account>:db-proxy:prx-<hash>`.
- **`rds:` namespace.** RDS Proxy rides the RDS control plane — IAM actions and ARNs use `rds`, not a `proxy` namespace.

## Secure-by-default decisions

| Posture | Default | Opt-out |
|---|---|---|
| In-transit TLS | `require_tls = true` | `require_tls = false` (discouraged) |
| IAM authentication | `auth[*].iam_auth = "REQUIRED"` where supported | `"DISABLED"` (falls back to secret password) |
| Idle client timeout | conservative default (e.g. 1800s) | tune via variable |
| Debug logging | `debug_logging = false` (may log query text) | `true` (exception — can expose NPI in logs) |
| Public exposure | proxy lives in private subnets only | n/a (no public option) |

## Design decisions

- One composite owns the proxy, its default target group, target registration,
  and extra endpoints — the full proxy fronting one backing database from a
  single call.
- Credentials are **never** module variables; they are referenced as Secrets
  Manager ARNs and read at runtime by the proxy's IAM role (`iam:PassRole` +
  `secretsmanager:GetSecretValue`).
- The backing DB is referenced by identifier, keeping the proxy module's blast
  radius to proxy-only resources.
- Additional endpoints are an optional `map(object)` keyed by endpoint name,
  supporting read/write splitting.
