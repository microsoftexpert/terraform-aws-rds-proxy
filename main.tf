###############################################################################
# tf_mod_aws_rds_proxy — main
#
# Composite: a secure-by-default Amazon RDS Proxy. The proxy is the keystone
# resource named `this`; the module also owns its default target group
# (connection-pool tuning), the registered target (RDS instance or Aurora
# cluster), and any additional read/write proxy endpoints.
#
# Secure baseline: TLS required, IAM client auth required by default, debug
# logging off, conservative idle timeout, private subnets only. Credentials are
# never module inputs — the proxy reads them at runtime from Secrets Manager via
# the caller-supplied IAM role (auth[*].secret_arn + role_arn).
###############################################################################

locals {
 # Register the backing database as a target only when an identifier is given;
 # callers may register out of band by leaving both null. for_each (not count)
 # keeps the registration keyed and churn-free.
 register_target = var.db_instance_identifier != null || var.db_cluster_identifier != null
}

# ----------------------------------------------------------------------------
# DB proxy — keystone
# ----------------------------------------------------------------------------

resource "aws_db_proxy" "this" {
 name = var.name
 engine_family = var.engine_family
 role_arn = var.role_arn

 vpc_subnet_ids = var.vpc_subnet_ids
 vpc_security_group_ids = var.vpc_security_group_ids

 endpoint_network_type = var.endpoint_network_type
 target_connection_network_type = var.target_connection_network_type

 # Secure baseline: TLS required, debug logging off, conservative idle timeout.
 require_tls = var.require_tls
 debug_logging = var.debug_logging
 idle_client_timeout = var.idle_client_timeout
 default_auth_scheme = var.default_auth_scheme

 # Authorization — each entry binds a DB user to a Secrets Manager secret.
 dynamic "auth" {
 for_each = var.auth
 content {
 secret_arn = auth.value.secret_arn
 auth_scheme = try(auth.value.auth_scheme, null)
 iam_auth = try(auth.value.iam_auth, null)
 username = try(auth.value.username, null)
 description = try(auth.value.description, null)
 client_password_auth_type = try(auth.value.client_password_auth_type, null)
 }
 }

 tags = var.tags

 dynamic "timeouts" {
 for_each = length(var.timeouts) > 0 ? [var.timeouts]: []
 content {
 create = try(timeouts.value.create, null)
 update = try(timeouts.value.update, null)
 delete = try(timeouts.value.delete, null)
 }
 }
}

# ----------------------------------------------------------------------------
# Default target group — connection-pool tuning
#
# Implicitly created with the proxy; Terraform adopts it. replace_triggered_by
# keeps it tracked when the proxy is replaced (e.g. engine_family change).
# ----------------------------------------------------------------------------

resource "aws_db_proxy_default_target_group" "this" {
 db_proxy_name = aws_db_proxy.this.name

 connection_pool_config {
 connection_borrow_timeout = try(var.connection_pool_config.connection_borrow_timeout, null)
 init_query = try(var.connection_pool_config.init_query, null)
 max_connections_percent = try(var.connection_pool_config.max_connections_percent, null)
 max_idle_connections_percent = try(var.connection_pool_config.max_idle_connections_percent, null)
 session_pinning_filters = try(var.connection_pool_config.session_pinning_filters, null)
 }

 lifecycle {
 replace_triggered_by = [aws_db_proxy.this.id]
 }
}

# ----------------------------------------------------------------------------
# Target registration — the backing RDS instance OR Aurora cluster
# ----------------------------------------------------------------------------

resource "aws_db_proxy_target" "this" {
 for_each = local.register_target ? toset(["backing"]): toset([])

 db_proxy_name = aws_db_proxy.this.name
 target_group_name = aws_db_proxy_default_target_group.this.name

 db_instance_identifier = var.db_instance_identifier
 db_cluster_identifier = var.db_cluster_identifier

 lifecycle {
 replace_triggered_by = [aws_db_proxy.this.id]
 }
}

# ----------------------------------------------------------------------------
# Additional proxy endpoints — read/write splitting (keyed by stable map key)
# ----------------------------------------------------------------------------

resource "aws_db_proxy_endpoint" "this" {
 for_each = var.endpoints

 db_proxy_name = aws_db_proxy.this.name
 db_proxy_endpoint_name = coalesce(each.value.name, each.key)
 target_role = each.value.target_role

 vpc_subnet_ids = each.value.vpc_subnet_ids != null ? each.value.vpc_subnet_ids: var.vpc_subnet_ids
 vpc_security_group_ids = each.value.vpc_security_group_ids != null ? each.value.vpc_security_group_ids: var.vpc_security_group_ids

 tags = merge(var.tags, try(each.value.tags, {}))
}
