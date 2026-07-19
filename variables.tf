###############################################################################
# tf_mod_aws_rds_proxy — variables
#
# Variable order (house style): identity first, then required arguments, then
# optional configuration, then tags, then timeouts last.
###############################################################################

# ----------------------------------------------------------------------------
# Identity
# ----------------------------------------------------------------------------

variable "name" {
 description = <<EOT
The identifier for the DB proxy. This is the proxy's identity — changing it
replaces the proxy. Must be unique per account per Region, begin with a letter,
contain only ASCII letters, digits, and hyphens, and must not end with a hyphen
or contain two consecutive hyphens.
EOT
 type = string

 validation {
 condition = can(regex("^[A-Za-z][A-Za-z0-9]*(-[A-Za-z0-9]+)*$", var.name))
 error_message = "name must begin with a letter and contain only ASCII letters, digits, and single (non-consecutive, non-trailing) hyphens."
 }
}

# ----------------------------------------------------------------------------
# Required arguments
# ----------------------------------------------------------------------------

variable "engine_family" {
 description = <<EOT
The kinds of databases the proxy can connect to; determines the database network
protocol the proxy understands. FORCE-NEW — changing this destroys and recreates
the proxy. Use "MYSQL" for Aurora MySQL / RDS MariaDB / RDS MySQL, "POSTGRESQL"
for Aurora PostgreSQL / RDS PostgreSQL, and "SQLSERVER" for RDS SQL Server.
EOT
 type = string

 validation {
 condition = contains(["MYSQL", "POSTGRESQL", "SQLSERVER"], var.engine_family)
 error_message = "engine_family must be one of \"MYSQL\", \"POSTGRESQL\", or \"SQLSERVER\"."
 }
}

variable "role_arn" {
 description = <<EOT
ARN of the IAM role the proxy assumes to read the credential secret(s) from AWS
Secrets Manager (and to decrypt them when a CMK is used). Wire from
tf_mod_aws_iam_role (arn output); the role must trust rds.amazonaws.com and allow
secretsmanager:GetSecretValue (plus kms:Decrypt for CMK-encrypted secrets) on
each auth[*].secret_arn. The Terraform identity needs iam:PassRole on this role.
EOT
 type = string
}

variable "vpc_subnet_ids" {
 description = <<EOT
List of VPC subnet IDs to associate with the proxy. Provide subnets in at least
two Availability Zones in the proxy's VPC. Wire from tf_mod_aws_vpc
(private_subnet_ids) — the proxy lives in private subnets only; there is no
public option. NOTE: subnets in AZs that do not support DB proxies can cause
perpetual plan drift; restrict to supported AZs.
EOT
 type = list(string)

 validation {
 condition = length(var.vpc_subnet_ids) >= 2
 error_message = "vpc_subnet_ids must contain at least two subnets spanning two or more Availability Zones."
 }
}

variable "auth" {
 description = <<EOT
List of authorization mechanisms the proxy uses to log in to the backing database
as a specific user. At least one entry is required. Credentials are NEVER passed
to this module — each entry references a Secrets Manager secret ARN holding the
{username, password} pair. iam_auth controls whether CLIENTS authenticate to the
proxy with IAM tokens; it defaults to "REQUIRED" (secure baseline) — set
"DISABLED" to fall back to secret-password client auth.

Per-entry object:
 secret_arn - (required) Secrets Manager secret ARN with the DB user credentials. Wire from tf_mod_aws_secrets_manager.
 auth_scheme - (optional) proxy-to-database auth scheme. Only "SECRETS" is valid. Defaults to "SECRETS".
 iam_auth - (optional) client-to-proxy IAM auth: "REQUIRED" (default), "DISABLED", or "ENABLED".
 username - (optional) the database username the proxy connects as. Defaults to the username in the secret.
 description - (optional) free-text description of this auth entry.
 client_password_auth_type - (optional) client password auth type, e.g. "MYSQL_NATIVE_PASSWORD", "POSTGRES_SCRAM_SHA_256", "SQL_SERVER_AUTHENTICATION".
EOT
 type = list(object({
 secret_arn = string
 auth_scheme = optional(string, "SECRETS")
 iam_auth = optional(string, "REQUIRED")
 username = optional(string)
 description = optional(string)
 client_password_auth_type = optional(string)
 }))

 validation {
 condition = length(var.auth) >= 1
 error_message = "auth must contain at least one entry referencing a Secrets Manager secret ARN."
 }

 validation {
 condition = alltrue([for a in var.auth: a.auth_scheme == "SECRETS"])
 error_message = "auth[*].auth_scheme must be \"SECRETS\" (the only supported value)."
 }

 validation {
 condition = alltrue([for a in var.auth: contains(["REQUIRED", "DISABLED", "ENABLED"], a.iam_auth)])
 error_message = "auth[*].iam_auth must be one of \"REQUIRED\", \"DISABLED\", or \"ENABLED\"."
 }

 validation {
 condition = alltrue([
 for a in var.auth: a.client_password_auth_type == null || contains([
 "MYSQL_CACHING_SHA2_PASSWORD", "MYSQL_NATIVE_PASSWORD",
 "POSTGRES_SCRAM_SHA_256", "POSTGRES_MD5", "SQL_SERVER_AUTHENTICATION"
 ], coalesce(a.client_password_auth_type, "MYSQL_NATIVE_PASSWORD"))
 ])
 error_message = "auth[*].client_password_auth_type must be one of MYSQL_CACHING_SHA2_PASSWORD, MYSQL_NATIVE_PASSWORD, POSTGRES_SCRAM_SHA_256, POSTGRES_MD5, or SQL_SERVER_AUTHENTICATION when set."
 }
}

# ----------------------------------------------------------------------------
# Optional networking
# ----------------------------------------------------------------------------

variable "vpc_security_group_ids" {
 description = <<EOT
List of VPC security group IDs to associate with the proxy. Wire from
tf_mod_aws_security_group. Defaults to []; supply at least one purpose-built group
permitting the DB port from clients for PII/privacy-regulation workloads.
EOT
 type = list(string)
 default = []
}

variable "endpoint_network_type" {
 description = <<EOT
Network type of the proxy's default endpoint: "IPV4", "IPV6", or "DUAL". Defaults
to "IPV4". If "IPV6", the proxy subnets must be IPv6-only and
target_connection_network_type must be "IPV6".
EOT
 type = string
 default = "IPV4"

 validation {
 condition = contains(["IPV4", "IPV6", "DUAL"], var.endpoint_network_type)
 error_message = "endpoint_network_type must be one of \"IPV4\", \"IPV6\", or \"DUAL\"."
 }
}

variable "target_connection_network_type" {
 description = "Network type the proxy uses to connect to the target database: \"IPV4\" or \"IPV6\". Defaults to \"IPV4\"."
 type = string
 default = "IPV4"

 validation {
 condition = contains(["IPV4", "IPV6"], var.target_connection_network_type)
 error_message = "target_connection_network_type must be \"IPV4\" or \"IPV6\"."
 }
}

# ----------------------------------------------------------------------------
# Security / behavior — TLS required by default (in-transit secure baseline)
# ----------------------------------------------------------------------------

variable "require_tls" {
 description = <<EOT
Whether TLS encryption is required for client connections to the proxy. Defaults
to true (in-transit secure baseline) — clients must connect over TLS. Set
false only with a documented exception.
EOT
 type = bool
 default = true
}

variable "default_auth_scheme" {
 description = <<EOT
Default authentication scheme for client connections to the proxy and proxy
connections to the database: "NONE" or "IAM_AUTH". Defaults to "NONE" (per-entry
auth[*].iam_auth governs client IAM auth). Set "IAM_AUTH" to default the proxy to
IAM authentication.
EOT
 type = string
 default = "NONE"

 validation {
 condition = contains(["NONE", "IAM_AUTH"], var.default_auth_scheme)
 error_message = "default_auth_scheme must be \"NONE\" or \"IAM_AUTH\"."
 }
}

variable "idle_client_timeout" {
 description = <<EOT
Seconds a client connection to the proxy may be idle before the proxy disconnects
it. Defaults to 1800 (30 minutes) — a conservative baseline. May be set above
or below the database's own connection timeout.
EOT
 type = number
 default = 1800

 validation {
 condition = var.idle_client_timeout >= 1 && var.idle_client_timeout <= 28800
 error_message = "idle_client_timeout must be between 1 and 28800 seconds."
 }
}

variable "debug_logging" {
 description = <<EOT
Whether the proxy logs detailed SQL statement information. Defaults to false (secure baseline) — debug logs include the text of SQL statements and can expose
PII. Set true only as a temporary, documented debugging exception with log
safeguards in place.
EOT
 type = bool
 default = false
}

# ----------------------------------------------------------------------------
# Default target group — connection-pool tuning
# ----------------------------------------------------------------------------

variable "connection_pool_config" {
 description = <<EOT
Connection-pool settings for the proxy's default target group. Leave fields null
to use the RDS Proxy defaults.

Object:
 connection_borrow_timeout - (optional) seconds the proxy waits for a pooled connection when at max connections.
 init_query - (optional) semicolon-separated SQL run on each new DB connection (e.g. "SET x=1, y=2").
 max_connections_percent - (optional) max pool size as a percent of the database's max_connections.
 max_idle_connections_percent - (optional) how aggressively idle connections are closed, as a percent of max_connections.
 session_pinning_filters - (optional) SQL operation classes exempted from session pinning. Only "EXCLUDE_VARIABLE_SETS" is allowed (MySQL only).
EOT
 type = object({
 connection_borrow_timeout = optional(number)
 init_query = optional(string)
 max_connections_percent = optional(number)
 max_idle_connections_percent = optional(number)
 session_pinning_filters = optional(list(string))
 })
 default = {}

 validation {
 condition = try(alltrue([for f in coalesce(var.connection_pool_config.session_pinning_filters, []): f == "EXCLUDE_VARIABLE_SETS"]), true)
 error_message = "connection_pool_config.session_pinning_filters may only contain \"EXCLUDE_VARIABLE_SETS\"."
 }

 validation {
 condition = var.connection_pool_config.max_connections_percent == null || try(var.connection_pool_config.max_connections_percent >= 1 && var.connection_pool_config.max_connections_percent <= 100, false)
 error_message = "connection_pool_config.max_connections_percent must be between 1 and 100 when set."
 }

 validation {
 condition = var.connection_pool_config.max_idle_connections_percent == null || try(var.connection_pool_config.max_idle_connections_percent >= 0 && var.connection_pool_config.max_idle_connections_percent <= 100, false)
 error_message = "connection_pool_config.max_idle_connections_percent must be between 0 and 100 when set."
 }
}

# ----------------------------------------------------------------------------
# Target registration — the backing RDS instance OR Aurora cluster
# ----------------------------------------------------------------------------

variable "db_instance_identifier" {
 description = <<EOT
Identifier of the backing RDS DB instance to register as the proxy target.
FORCE-NEW on the registration. Mutually exclusive with db_cluster_identifier.
Wire from tf_mod_aws_rds (id). Leave null when registering an Aurora cluster (or
when registering the target out of band).
EOT
 type = string
 default = null
}

variable "db_cluster_identifier" {
 description = <<EOT
Identifier of the backing Aurora DB cluster to register as the proxy target.
FORCE-NEW on the registration. Mutually exclusive with db_instance_identifier.
Wire from tf_mod_aws_rds_aurora (cluster_identifier). Leave null when registering
an RDS instance (or when registering the target out of band).
EOT
 type = string
 default = null

 validation {
 condition = !(var.db_instance_identifier != null && var.db_cluster_identifier != null)
 error_message = "Set only one of db_instance_identifier or db_cluster_identifier — a proxy target registers either an RDS instance or an Aurora cluster, not both."
 }
}

# ----------------------------------------------------------------------------
# Additional proxy endpoints — read/write splitting
# ----------------------------------------------------------------------------

variable "endpoints" {
 description = <<EOT
Map of additional proxy endpoints keyed by a stable, caller-supplied name (the
key becomes the endpoint identifier unless overridden). Use these for read/write
splitting — e.g. a READ_ONLY endpoint fanned out to Aurora readers.

Per-endpoint object:
 target_role - (optional) "READ_WRITE" (default) or "READ_ONLY". READ_ONLY requires an Aurora cluster target.
 vpc_subnet_ids - (optional) subnet IDs for the endpoint. Defaults to the proxy's vpc_subnet_ids.
 vpc_security_group_ids - (optional) security group IDs for the endpoint. Defaults to the proxy's vpc_security_group_ids.
 name - (optional) explicit endpoint identifier. Defaults to the map key.
 tags - (optional) per-endpoint tags merged over module tags.
EOT
 type = map(object({
 target_role = optional(string, "READ_WRITE")
 vpc_subnet_ids = optional(list(string))
 vpc_security_group_ids = optional(list(string))
 name = optional(string)
 tags = optional(map(string), {})
 }))
 default = {}

 validation {
 condition = alltrue([for e in var.endpoints: contains(["READ_WRITE", "READ_ONLY"], e.target_role)])
 error_message = "endpoints[*].target_role must be \"READ_WRITE\" or \"READ_ONLY\"."
 }
}

# ----------------------------------------------------------------------------
# Universal tail: tags, then timeouts
# ----------------------------------------------------------------------------

variable "tags" {
 description = <<EOT
A map of tags to assign to all taggable resources created by this module.
These merge with provider-level default_tags; resource tags win on key conflict.
The computed tags_all output reflects the merged set.
EOT
 type = map(string)
 default = {}
}

variable "timeouts" {
 description = "Optional Terraform operation timeouts for the DB proxy (e.g. create/update \"30m\", delete \"60m\")."
 type = object({
 create = optional(string)
 update = optional(string)
 delete = optional(string)
 })
 default = {}
}
