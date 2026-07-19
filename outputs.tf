###############################################################################
# tf_mod_aws_rds_proxy — outputs
#
# Primary outputs are id + arn (the cross-resource reference type) and tags_all,
# plus the proxy-specific endpoints and child-resource identifiers callers wire
# into application connection strings and downstream modules.
###############################################################################

output "id" {
 description = "The DB proxy id (its name / ARN per the provider)."
 value = aws_db_proxy.this.id
}

output "arn" {
 description = "The ARN of the DB proxy (cross-resource reference type)."
 value = aws_db_proxy.this.arn
}

output "name" {
 description = "The name (identifier) of the DB proxy."
 value = aws_db_proxy.this.name
}

output "endpoint" {
 description = "The default endpoint host clients use to connect to the proxy (use in the application connection string)."
 value = aws_db_proxy.this.endpoint
}

output "engine_family" {
 description = "The engine family the proxy speaks (MYSQL / POSTGRESQL / SQLSERVER)."
 value = aws_db_proxy.this.engine_family
}

output "default_target_group_arn" {
 description = "ARN of the proxy's default target group (connection-pool config)."
 value = aws_db_proxy_default_target_group.this.arn
}

output "default_target_group_name" {
 description = "Name of the proxy's default target group."
 value = aws_db_proxy_default_target_group.this.name
}

output "target" {
 description = <<EOT
The registered backing-database target, or null when no target is registered by
this module. Includes endpoint (RDS instance only), port, rds_resource_id, and
type (RDS_INSTANCE / TRACKED_CLUSTER).
EOT
 value = local.register_target ? {
 id = aws_db_proxy_target.this["backing"].id
 endpoint = aws_db_proxy_target.this["backing"].endpoint
 port = aws_db_proxy_target.this["backing"].port
 rds_resource_id = aws_db_proxy_target.this["backing"].rds_resource_id
 type = aws_db_proxy_target.this["backing"].type
 }: null
}

output "proxy_endpoints" {
 description = "Map of additional endpoint key => connection host. Use for read/write splitting."
 value = { for k, v in aws_db_proxy_endpoint.this: k => v.endpoint }
}

output "proxy_endpoint_arns" {
 description = "Map of additional endpoint key => endpoint ARN."
 value = { for k, v in aws_db_proxy_endpoint.this: k => v.arn }
}

output "proxy_endpoint_ids" {
 description = "Map of additional endpoint key => endpoint id (DB-PROXY-NAME/DB-PROXY-ENDPOINT-NAME)."
 value = { for k, v in aws_db_proxy_endpoint.this: k => v.id }
}

output "tags_all" {
 description = "All tags on the proxy, including those inherited from provider default_tags (resource tags win on key conflict)."
 value = aws_db_proxy.this.tags_all
}
