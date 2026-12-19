variable "enable_aws_load_balancer_controller_explicit_deny" {
  description = "Safety switch: set to false to disable creating the aws-load-balancer-controller explicit deny policy and attachment."
  type        = bool
  default     = true
}
variable "cluster_name" {
  description = "The name of the cluster. Has to be unique per region per account."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.cluster_name)) && length(var.cluster_name) <= 48
    error_message = "Cluster name must contain only lowercase alphanumeric characters or hyphens and be at most 48 characters long"
  }
}

variable "environment" {
  description = "Environment of cluster"
  type        = string
  validation {
    condition     = can(regex("\\w+", var.environment))
    error_message = "Environment name must be lowercase alphanumeric characters or hyphens"
  }
}

variable "region" {
  description = "AWS Region"
  type        = string
  validation {
    condition     = can(regex("^([a-z0-9]+(-[a-z0-9]+)*)$", var.region)) && length(regex("^([a-z0-9]+(-[a-z0-9]+)*)$", var.region)) > 0
    error_message = "AWS Region must contain only lowercase letters, digits and hyphens"
  }
}

variable "cluster_version" {
  description = "The Kubernetes version to use for the cluster."
  type        = string
  default     = "1.36"
}

variable "vpc_config" {
  description = "VPC configuration from aws/vps module"
  type = object({
    vpc_id          = string
    private_subnets = list(string)
    public_subnets  = list(string)
  })
  validation {
    condition = (
      can(regex("^vpc-\\w", var.vpc_config.vpc_id)) &&
      alltrue([for subnet in var.vpc_config.private_subnets : can(regex("subnet-\\w+", subnet))]) &&
      alltrue([for subnet in var.vpc_config.public_subnets : can(regex("subnet-\\w+", subnet))])
    )
    error_message = "Invalid VPC configuration"
  }
}

variable "use_private_subnets" {
  description = "Set to `true` to place EKS node groups in private subnets, `false` to use public subnets."
  type        = bool
  default     = true
}

variable "vpc_cni_version_override" {
  description = "The version of the VPC CNI plugin to use. If not specified, the default version for the cluster version will be used."
  type        = string
  default     = ""
  validation {
    condition     = var.vpc_cni_version_override != "" ? can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", var.vpc_cni_version_override)) : true
    error_message = "Expected an EKS add-on version such as v1.23.3-eksbuild.1, or an empty string."
  }
}

variable "on_demand_base_capacity" {
  description = "The number of minimum on-demand instances to launch."
  type        = number
  default     = 1
}

variable "kubernetes_provider_enabled" {
  description = "Create Kubernetes resources. Set to false for initial cluster creation and before cluster removal."
  type        = bool
  default     = true
}

variable "config_maps" {
  description = "Non-secret ConfigMaps to manage in existing namespaces, keyed by a stable Terraform identifier. Values are stored in Terraform state."
  type = map(object({
    name      = string
    namespace = string
    data      = map(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for config_map in values(var.config_maps) :
      try(config_map.name != null && config_map.name != "" && config_map.namespace != null && config_map.namespace != "" && config_map.data != null, false)
    ])
    error_message = "Each ConfigMap must have a non-empty name and namespace and a non-null data map."
  }

  validation {
    condition     = try(length(distinct([for config_map in values(var.config_maps) : jsonencode([config_map.namespace, config_map.name])])) == length(var.config_maps), false)
    error_message = "Each ConfigMap must have a unique namespace and name."
  }
}

variable "namespace_creator_groups" {
  description = "Additional Kubernetes groups bound to the existing NamespaceCreator ClusterRole. Requires that role to grant only namespace creation."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for group in var.namespace_creator_groups : group != null && group != ""])
    error_message = "Namespace creator groups must not be null or empty strings."
  }
}

variable "kube_ops_enabled" {
  description = "Whether to create a role and association for kube-ops"
  type        = bool
  default     = true
}

variable "ecr_credentials_sync_enabled" {
  description = "Whether to create a role and Pod Identity association for the argocd/ecr-credentials-sync CronJob so it can call ecr:GetAuthorizationToken without IMDS"
  type        = bool
  default     = true
}

variable "argocd_image_updater_enabled" {
  description = "Whether to create a role and Pod Identity association for the argocd/argocd-image-updater Deployment so it can read ECR image tags without IMDS"
  type        = bool
  default     = true
}

variable "github_deploy_cluster_admin_enabled" {
  description = "Include the default github-deploy cluster-admin mapping in aws-auth. Disable only after migrating platform callers and configuring application access; additional mappings and EKS access policies remain additive."
  type        = bool
  default     = true
  nullable    = false
}

variable "extra_role_mapping" {
  description = "Extra role mappings to add to the aws-auth configmap."
  type = list(object({
    rolearn  = string
    username = string
    groups   = list(string)
  }))
  default = []
  validation {
    condition = alltrue([
      for role_mapping in var.extra_role_mapping : (
        role_mapping.rolearn != "" ? can(regex("^arn:${data.aws_partition.current.partition}:iam::[0-9]{12}:role/[a-zA-Z0-9+=,.@_/-]+$", role_mapping.rolearn)) : true
      )
    ])
    error_message = "Invalid role mapping"
  }
}

variable "datadog_api_key" {
  description = "Datadog API key. Stored in kube-system namespace as a secret."
  type        = string
}

variable "use_private_subnets_for_internal_nlb" {
  description = "Set to `true` if you want to use private subnets for internal NLB"
  type        = bool
  default     = false
}

variable "internal_nlb_acm_arn" {
  description = "(Deprecated: use internal_cert_arn) The ARN of the certificate to use for internal NLB."
  type        = string
  default     = ""
  # commented due to tests passed, but in module it is not working
  # regex match certificate arn
  # validation {
  #   condition     = can(regex("^arn:${data.aws_partition.current.partition}:acm:[a-z0-9-]+:[0-9]{12}:certificate/[A-Za-z0-9\\-]+$", var.internal_nlb_acm_arn))
  #   error_message = "Invalid ACM ARN"
  # }
}

variable "efs_csi_driver_enabled" {
  description = "Whether to enable the EFS CSI driver (IAM Role & StorageClass)."
  type        = bool
  default     = false
}

variable "efs_throughput_mode" {
  description = "Throughput mode for the EKS EFS filesystem."
  type        = string
  default     = "bursting"
  nullable    = false

  validation {
    condition     = contains(["bursting", "elastic", "provisioned"], var.efs_throughput_mode)
    error_message = "EFS throughput mode must be bursting, elastic, or provisioned."
  }
}

variable "efs_provisioned_throughput_in_mibps" {
  description = "Provisioned EFS throughput in MiB/s; required only in provisioned mode."
  type        = number
  default     = null

  validation {
    condition = var.efs_provisioned_throughput_in_mibps == null ? (
      var.efs_throughput_mode != "provisioned"
      ) : (
      var.efs_throughput_mode == "provisioned" && var.efs_provisioned_throughput_in_mibps >= 1
    )
    error_message = "Provisioned mode requires at least 1 MiB/s; other modes require null provisioned throughput."
  }
}

variable "monitoring_enabled" {
  description = "Whether to enable monitoring (Datadog)."
  type        = bool
  default     = true
}

variable "monitor_system_workload_only" {
  description = "Monitor system workloads only (infra team)."
  type        = bool
  default     = false
}

variable "replicaset_incomplete_enabled" {
  description = "Whether to enable the ReplicaSet Incomplete alert."
  type        = bool
  default     = true
  nullable    = false
}

variable "replicaset_unavailable_enabled" {
  description = "Whether to enable the ReplicaSet Unavailable alert."
  type        = bool
  default     = true
  nullable    = false
}

variable "monitoring_external_enabled" {
  description = "Whether to enable external monitoring (Datadog Synthetics)."
  type        = bool
  default     = true
}

variable "monitoring_notification_channel" {
  description = "The Datadog notification channel to use for monitoring alerts (infra team)."
  type        = string
  default     = "@slack-TFH-infrastructure-alerts"
  validation {
    condition     = can(regex("^@(?:slack|webhook)-[A-Za-z0-9\\-]+$", var.monitoring_notification_channel))
    error_message = "Invalid notification channel"
  }
}

variable "monitoring_user_workload_notification_channel" {
  description = "Monitor user workload and send alerts to team channel/webhook)."
  type        = string
  default     = ""
  validation {
    condition     = var.monitoring_user_workload_notification_channel == "" ? true : can(regex("^@(?:slack|webhook)-[A-Za-z0-9\\-]+$", var.monitoring_user_workload_notification_channel))
    error_message = "Invalid notification channel"
  }
}

variable "monitoring_user_workload_team" {
  description = "The team tag for monitoring user workload."
  type        = string
  default     = ""
  validation {
    # has to be set when monitoring_user_workload_notification_channel is set
    condition     = var.monitoring_user_workload_notification_channel == "" ? true : can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.monitoring_user_workload_team))
    error_message = "Invalid team set"
  }
}

variable "monitoring_user_workload_excluded_namespaces" {
  description = "Namespaces excluded from user Kubernetes workload monitors. Cluster-wide storage and the separate OOM monitor are unchanged."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition = alltrue([
      for namespace in var.monitoring_user_workload_excluded_namespaces :
      length(namespace) <= 63 && can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", namespace))
    ])
    error_message = "Excluded namespaces must be valid Kubernetes namespace names."
  }
}

variable "monitoring_reachability_fail_locations" {
  description = "Number of locations to fail to trigger the reachability test"
  type        = number
  default     = 2
}

variable "monitoring_reachability_failure_duration" {
  description = "Time after first error when the reachability test is triggered"
  type        = number
  default     = 300
}

variable "alb_logs_bucket_id" {
  description = "The ID of the S3 bucket to store logs in for ALB."
  type        = string
  validation {
    condition = (
      can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.alb_logs_bucket_id)) &&
      !strcontains(var.alb_logs_bucket_id, "..") &&
      !startswith(var.alb_logs_bucket_id, "xn--") &&
      !startswith(var.alb_logs_bucket_id, "sthree-") &&
      !endswith(var.alb_logs_bucket_id, "-s3alias") &&
      !endswith(var.alb_logs_bucket_id, "--ol-s3")
    )
    error_message = "Invalid S3 bucket ID"
  }
}

variable "vector_s3_bucket_arns" {
  description = "S3 bucket ARNs Vector is allowed to write logs to. Empty disables Vector IAM role and pod identity association."
  type        = list(string)
  default     = ["arn:aws:s3:::wld-log-archive"]

  validation {
    condition     = alltrue([for arn in var.vector_s3_bucket_arns : can(regex("^arn:${data.aws_partition.current.partition}:s3:::[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", arn))])
    error_message = "Vector S3 bucket ARNs must be valid S3 bucket ARNs."
  }
}

variable "audit_logs" {
  description = "Forward EKS control plane logs to a regional CloudWatch Logs destination. Null destination_arn selects the commercial security-prod default; other partitions require an explicit destination."
  type = object({
    enabled         = optional(bool, true)
    destination_arn = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = var.audit_logs.destination_arn == null ? true : can(regex(
      "^arn:${data.aws_partition.current.partition}:logs:${var.region}:[0-9]{12}:destination:[A-Za-z0-9_./-]+$",
      var.audit_logs.destination_arn
    ))
    error_message = "audit_logs.destination_arn must be a CloudWatch Logs destination ARN in the cluster Region and partition, or null for the commercial security-prod default."
  }

  validation {
    condition     = !var.audit_logs.enabled || data.aws_partition.current.partition == "aws" || var.audit_logs.destination_arn != null
    error_message = "Set audit_logs.destination_arn explicitly outside the commercial AWS partition; the security-prod default is not reachable across partitions."
  }
}

variable "kubelet_extra_args" {
  description = "kubelet extra args to pass to the node group"
  type        = string
  default     = "--register-with-taints=critical:NoExecute"
}

variable "vpc_cni_enable_prefix_delegation" {
  description = "Enable prefix delegation for IPv6, allocate IPs in /28 blocks (instead of all at once)"
  type        = bool
  default     = false
}

variable "vpc_cni_warm_ip_target" {
  description = "Number of IPs to keep warm for each node to speed up pod scheduling"
  type        = string
  default     = "4"
}

variable "vpc_cni_warm_eni_target" {
  description = "Number of ENIs to keep warm for each node to speed up pod scheduling"
  type        = string
  default     = "1"
}

variable "internal_tls_listener_version" {
  description = "Minimum TLS version for internal Gateway ALB and NLB listeners."
  type        = string
  default     = "1.3"
  validation {
    condition     = var.internal_tls_listener_version == "1.2" || var.internal_tls_listener_version == "1.3"
    error_message = "Only TLS >= 1.2 or 1.3 are supported"
  }
}

variable "external_tls_listener_version" {
  description = "Minimum TLS version for external Gateway ALB and NLB listeners."
  type        = string
  default     = "1.3"
  validation {
    condition     = var.external_tls_listener_version == "1.2" || var.external_tls_listener_version == "1.3"
    error_message = "Only TLS >= 1.2 or 1.3 are supported"
  }
}

variable "external_alb_hsts_header_value" {
  description = "HSTS header for external Gateway ALBs. Use an empty string to disable ALB insertion or max-age=0 to clear returning clients' cached HSTS. Full listener overrides take precedence."
  type        = string
  default     = "max-age=31536000"
  nullable    = false
}

variable "argocd_role_arn" {
  description = "The ARN of the remote ArgoCD role used to assume eks-cluster role"
  type        = string
  default     = null
  validation {
    condition     = var.argocd_role_arn != null ? can(regex("^arn:${data.aws_partition.current.partition}:iam::\\d{12}:role/[A-Za-z0-9\\-]+$", var.argocd_role_arn)) : true
    error_message = "Invalid IAM role ARN"
  }
}

variable "static_autoscaling_group" {
  description = "Configuration for static autoscaling group"
  type = object({
    size = number
    arch = optional(string, null)
    type = string
  })
  default = null
  validation {
    condition = var.static_autoscaling_group == null ? true : (
      can(regex("\\d+", var.static_autoscaling_group.size)) &&
      var.static_autoscaling_group.size > 0 &&
      can(regex("\\w+", var.static_autoscaling_group.type)) &&
      var.static_autoscaling_group.arch != null ? can(regex("arm64|x86_64", var.static_autoscaling_group.arch)) : true
    )
    error_message = "Invalid static autoscaling group configuration"
  }
}

variable "additional_security_group_rules" {
  description = "Additional security group rules"
  type = list(object({
    type      = string
    from_port = number
    to_port   = number
    protocol  = string

    description                   = optional(string)
    cidr_blocks                   = optional(list(string))
    ipv6_cidr_blocks              = optional(list(string))
    prefix_list_ids               = optional(list(string))
    self                          = optional(bool)
    source_cluster_security_group = optional(bool, false)
    sg_id                         = optional(string)
  }))
  default = []
  validation {
    condition = alltrue([
      for rule in var.additional_security_group_rules : (
        can(regex("\\d+", rule.from_port)) &&
        rule.from_port >= 0 && rule.from_port <= 65535 &&
        can(regex("\\d+", rule.to_port)) &&
        rule.to_port >= 0 && rule.to_port <= 65535 &&
        can(regex("TCP|UDP|ICMP|tcp|udp|icmp|-1", rule.protocol))
      )
    ])
    error_message = "Invalid security group rule configuration"
  }
}

variable "alb_idle_timeout" {
  description = "The time in seconds that the connection is allowed to be idle"
  type        = number
  default     = 60
  validation {
    condition     = var.alb_idle_timeout >= 1 && var.alb_idle_timeout <= 4000
    error_message = "Invalid idle timeout"
  }
}

variable "node_instance_profile_inline_policies" {
  description = "Inline policies to attach to the node instance profile. Key is the name of the policy, value is the policy document."
  type        = map(string)
  default     = {}
}

variable "open_to_all" {
  description = "Set to `true` if you want to open the cluster to all traffic from internet"
  type        = bool
  default     = false
}

variable "additional_open_ports" {
  description = "Additional ports accessible from the Internet for the ALB"
  type = set(object({
    port     = number
    protocol = optional(string, "tcp")
  }))
  default = []
  validation {
    condition = alltrue([
      for port in var.additional_open_ports : (
        can(regex("\\d+", port.port)) &&
        port.port >= 0 && port.port <= 65535 &&
        can(regex("TCP|UDP|tcp|udp", port.protocol))
      )
    ])
    error_message = "Invalid port configuration"
  }
}

variable "drop_invalid_header_fields" {
  description = "Drop invalid header fields"
  type        = bool
  default     = true
}

variable "dockerhub_pull_through_cache_repositories_arn" {
  description = "Repository ARN pattern for the DockerHub pull-through cache. The default targets the commercial internal-tools cache; other partitions must supply a cache in their own partition."
  type        = string
  default     = "arn:aws:ecr:us-east-1:507152310572:repository/docker-cache/*" # internal-tools docker-cache ECR repositories
  validation {
    condition     = can(regex("^arn:${data.aws_partition.current.partition}:ecr:[a-z0-9-]+:[0-9]{12}:repository/.+$", var.dockerhub_pull_through_cache_repositories_arn))
    error_message = "Invalid ECR repository ARN"
  }
}

variable "cluster_endpoint_public_access" {
  description = "Indicates whether or not the Amazon EKS public API server endpoint is enabled"
  type        = bool
  default     = false
}

variable "public_access_cidrs" {
  description = "List of CIDR blocks. Indicates which CIDR blocks can access the Amazon EKS public API server endpoint when enabled."
  type        = list(string)
  default     = ["0.0.0.0/0"]
  validation {
    condition     = alltrue([for cidr in var.public_access_cidrs : can(cidrnetmask(cidr))])
    error_message = "All public access CIDRs must be valid CIDR blocks."
  }
}

variable "external_check_locations" {
  description = "List of DD locations to check cluster availability from"
  type        = list(string)
  default = [
    "azure:eastus",
    "aws:eu-central-1",
    "gcp:asia-northeast1",
  ]
}

variable "http_put_response_hop_limit" {
  description = "IP TTL applied to IMDSv2 token responses, set as metadata_options.http_put_response_hop_limit on every node launch template. Must be between 1 and 64. At 1 the response stays in the host network namespace, so a Pod one hop away cannot reach 169.254.169.254 and assume the node IAM role. Pods with hostNetwork: true share that namespace and are unaffected."
  type        = number
  default     = 1
  validation {
    condition     = var.http_put_response_hop_limit >= 1 && var.http_put_response_hop_limit <= 64
    error_message = "Invalid hop limit. Must be between 1 and 64"
  }
}

variable "authentication_mode" {
  description = "The authentication mode for the cluster. Valid values are `CONFIG_MAP`, `API` or `API_AND_CONFIG_MAP`"
  type        = string
  default     = "API_AND_CONFIG_MAP"
  validation {
    condition     = var.authentication_mode == "CONFIG_MAP" || var.authentication_mode == "API" || var.authentication_mode == "API_AND_CONFIG_MAP"
    error_message = "Invalid authentication mode"
  }
}

variable "aws_devops_agent_access_enabled" {
  description = "Add account-local AWS DevOps Agent access when EKS API authentication is enabled. Disable if the account role is absent or its access entry is managed separately."
  type        = bool
  default     = true
}

variable "access_entries" {
  description = "Map of access entries to add to the cluster"
  type = map(object({
    principal_arn           = string
    kubernetes_groups       = optional(list(string), null)
    type                    = optional(string, "STANDARD")
    tags                    = optional(map(string), {})
    access_scope_type       = optional(string, "namespace")
    access_scope_namespaces = optional(list(string), [])
    policy_arn              = optional(string)
  }))
  default = {}

  validation {
    condition = alltrue([
      for entry in values(var.access_entries) : entry.policy_arn == null ? true : trimspace(entry.policy_arn) != ""
    ])
    error_message = "An explicit access_entries policy_arn must not be empty; omit it to use the partition's default namespace-admin policy."
  }
}

variable "s3_mountpoint_csi_driver_enabled" {
  description = "Whether to enable the S3 mountpoint CSI driver"
  type        = bool
  default     = false
}

variable "s3_mountpoint_csi_s3_bucket_arns" {
  description = "List of S3 bucket ARNs to allow access from the S3 mountpoint CSI driver"
  type        = list(string)
  default     = ["*"]
}

variable "memory_limits_low_perc_enabled" {
  description = "Enable memory limits low percentage alert"
  type        = bool
  default     = false
}

variable "node_monitoring_agent_enabled" {
  description = "Enable node monitoring agent"
  type        = bool
  default     = false
}

variable "coredns_min_replicas" {
  description = "Minimum number of replicas for CoreDNS"
  type        = number
  default     = 2
}

variable "coredns_max_replicas" {
  description = "Maximum number of replicas for CoreDNS"
  type        = number
  default     = 10
}

variable "additional_cluster_security_group_rules" {
  description = "Additional cluster security group rules"
  type = list(object({
    type      = string
    from_port = number
    to_port   = number
    protocol  = string

    description                = optional(string)
    cidr_blocks                = optional(list(string))
    ipv6_cidr_blocks           = optional(list(string))
    prefix_list_ids            = optional(list(string))
    self                       = optional(bool)
    source_node_security_group = optional(bool, false)
    sg_id                      = optional(string)
  }))
  default = []
  validation {
    condition = alltrue([
      for rule in var.additional_cluster_security_group_rules : (
        can(regex("\\d+", rule.from_port)) &&
        rule.from_port >= 0 && rule.from_port <= 65535 &&
        can(regex("\\d+", rule.to_port)) &&
        rule.to_port >= 0 && rule.to_port <= 65535 &&
        can(regex("TCP|UDP|ICMP|tcp|udp|icmp|-1", rule.protocol))
      )
    ])
    error_message = "Invalid security group rule configuration"
  }
}

variable "tfe_cidr" {
  description = "Terraform Enterprise CIDR block"
  type        = string
  default     = "10.52.160.0/20"

  validation {
    condition     = can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", var.tfe_cidr))
    error_message = "Terraform Enterprise CIDR must be a valid CIDR block."
  }
}

variable "gha_cidr_us_east_1" {
  description = "GitHub Actions CIDR block for us-east-1"
  type        = string
  default     = "10.0.96.0/20"

  validation {
    condition     = can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", var.gha_cidr_us_east_1))
    error_message = "GitHub Actions CIDR must be a valid CIDR block."
  }
}

variable "gha_cidr_eu_central_1" {
  description = "GitHub Actions CIDR block for eu-central-1"
  type        = string
  default     = "10.52.0.0/20"

  validation {
    condition     = can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}$", var.gha_cidr_eu_central_1))
    error_message = "GitHub Actions CIDR must be a valid CIDR block."
  }
}

variable "enclaves_instance_type" {
  description = "Instance type for Nitro Enclaves"
  type        = string
  default     = "m7a.2xlarge"
  validation {
    condition     = can(regex("^(c5|c5d|c5n|c6i|c6id|c6in|c7i|m5|m5d|m5dn|m5n|m5zn|m6i|m6id|m6idn|m6in|m7i|m7a|r5|r5b|r5d|r5dn|r5n|r6i|r6id|r6idn|r6in|r7i|x2idn|x2iedn|x2iezn|z1d)\\.(xlarge|2xlarge|4xlarge|8xlarge|12xlarge|16xlarge|32xlarge)$", var.enclaves_instance_type)) || can(regex("^(c6g|c6gd|c6gn|c7g|m6g|m6gd|r6g|r6gd|x2gd)\\.(large|xlarge|2xlarge|4xlarge|8xlarge|12xlarge|16xlarge)$", var.enclaves_instance_type))
    error_message = "Invalid instance type for Nitro Enclaves. Must be Intel/AMD instances with at least 4 vCPUs (excluding c7i.24xlarge, c7i.48xlarge, m7i.24xlarge, m7i.48xlarge) or Graviton instances with at least 2 vCPUs (excluding excluded families)."
  }
}

variable "enclaves_cpu_allocation" {
  description = "Number of CPUs to allocate for Nitro Enclaves per node"
  type        = string
  default     = "4"
}

variable "enclaves_memory_allocation" {
  description = "Memory in MiB to allocate for Nitro Enclaves per node"
  type        = string
  default     = "4096"

  validation {
    condition     = can(tonumber(var.enclaves_memory_allocation)) && tonumber(var.enclaves_memory_allocation) % 1024 == 0
    error_message = "Enclave memory allocation must be a multiple of 1024 MiB."
  }
}

variable "enclave_tracks" {
  description = "Additional enclave tracks for multi-version deployments. Key is used as track identifier."
  type = map(object({
    autoscaling_group = optional(object({
      size     = optional(number, 1)
      min_size = optional(number, 0)
      max_size = optional(number, 10)
    }), {})
    instance_type  = optional(string)
    cpu_allocation = optional(string)
    # Cluster Autoscaler's advertised hugepage capacity in MiB. Null preserves
    # the legacy behavior of deriving it from memory_allocation.
    hugepages         = optional(string)
    memory_allocation = optional(string)
    arch              = optional(string, "amd64")
  }))
  default = {}

  validation {
    condition = alltrue([
      for k, v in var.enclave_tracks :
      can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", k)) && length(k) <= 30
    ])
    error_message = "Track keys must be valid Kubernetes labels (lowercase alphanumeric, hyphens, max 30 chars)"
  }

  validation {
    condition = alltrue([
      for _, v in var.enclave_tracks :
      v.memory_allocation == null || (can(tonumber(v.memory_allocation)) && tonumber(v.memory_allocation) % 1024 == 0)
    ])
    error_message = "Each enclave track memory allocation must be a multiple of 1024 MiB."
  }

  validation {
    condition = alltrue([
      for _, v in var.enclave_tracks :
      v.hugepages == null || (can(tonumber(v.hugepages)) && tonumber(v.hugepages) > 0 && tonumber(v.hugepages) % 1024 == 0)
    ])
    error_message = "Each enclave track hugepages value must be a positive multiple of 1024 MiB."
  }
}

variable "storage_class" {
  description = "Configuration for the storage class that defines how volumes are allocated in Kubernetes."

  type = object({
    volume_binding_mode    = optional(string, "WaitForFirstConsumer")
    allow_volume_expansion = optional(bool, true)
  })

  default = {
    volume_binding_mode    = "WaitForFirstConsumer"
    allow_volume_expansion = true
  }

  validation {
    condition = (
      contains(["WaitForFirstConsumer", "Immediate"], var.storage_class.volume_binding_mode)
    )
    error_message = "volume_binding_mode must be one of: 'WaitForFirstConsumer' or 'Immediate'."
  }
}

# https://github.com/worldcoin/terraform-datadog-kubernetes/blob/main/deploy-desired-vs-status-variables.tf#L6-L16
variable "deploy_desired_vs_status_warning" {
  description = "Threshold for warning for Desired pods vs current pods (Deployments)"
  type        = number
  default     = 1
}
variable "deploy_desired_vs_status_critical" {
  description = "Threshold for critical for Desired pods vs current pods (Deployments)"
  type        = number
  default     = 10
}
variable "deploy_desired_vs_status_evaluation_period" {
  description = "Evaluation period for Desired pods vs current pods (Deployments)"
  type        = string
  default     = "last_15m"
}

variable "vpc_cni_enable_pod_eni" {
  description = "Enable pod ENI support"
  type        = bool
  default     = false
}

variable "vpc_cni_pod_security_group_enforcing_mode" {
  description = "Set pod security group enforcing mode"
  type        = string
  default     = "standard"

  validation {
    condition     = can(regex("^(standard|strict)$", var.vpc_cni_pod_security_group_enforcing_mode))
    error_message = "Invalid pod security group enforcing mode. Must be 'standard' or 'strict'."
  }
}

variable "vpc_cni_enable_network_policy" {
  description = "Enable Kubernetes NetworkPolicy enforcement via the VPC CNI node agent"
  type        = bool
  default     = false
}

variable "vpc_cni_external_snat" {
  description = "Needed to enable cross-vpc pod-to-pod communication - see: https://github.com/aws/amazon-vpc-cni-k8s?tab=readme-ov-file#aws_vpc_k8s_cni_externalsnat"
  type        = string
  default     = false
}

variable "aws_load_balancer_iam_role_enabled" {
  description = "Whether to enable the IAM role for the AWS Load Balancer"
  type        = bool
  default     = true
}

variable "eks_node_group" {
  description = "Configuration for EKS node group"
  type = object({
    arch         = string
    types        = list(string)
    disk         = optional(number, 100)
    dns          = optional(string, "172.20.0.10")
    min_size     = optional(number, 1)
    desired_size = optional(number, 2)
    max_size     = optional(number, 2)
  })

  default = null

  validation {
    condition = var.eks_node_group == null ? true : (
      alltrue([
        for size in [var.eks_node_group.min_size, var.eks_node_group.desired_size, var.eks_node_group.max_size] :
        size >= 0 && size == floor(size)
      ]) &&
      var.eks_node_group.max_size >= 1 &&
      var.eks_node_group.min_size <= var.eks_node_group.desired_size &&
      var.eks_node_group.desired_size <= var.eks_node_group.max_size
    )
    error_message = "Node group sizes must be non-negative integers with min_size <= desired_size <= max_size and max_size >= 1."
  }
}

variable "aws_autoscaling_group_enabled" {
  description = "Whether to enable AWS Autoscaling group"
  type        = bool
  default     = true
}

variable "on_demand_percentage_above_base_capacity" {
  description = "The percentage of on-demand instances to use above the base capacity"
  type        = number
  default     = 50
}

variable "mtls_enabled" {
  description = "Enable mutual TLS (mTLS) on the ALB TLS listener"
  type        = bool
  default     = true
}

variable "mtls_s3_key" {
  description = "S3 object key of the CA bundle for the external Gateway API ALB in the regional wld-mtls-ca bucket."
  type        = string
  default     = "ca_cert/RootCA.pem"
  nullable    = false
}

variable "enable_deletion_protection" {
  description = "Whether to enable deletion protection on the Gateway API NLB/ALB load balancers. Set to false before destroying the cluster."
  type        = bool
  default     = true
}

# -- Gateway API NLB AZ-affinity (INFRA-6671) ---------------------------------
# Per-NLB toggles for `enable_cross_zone_load_balancing` (data plane) and
# `dns_record_client_routing_policy` (DNS plane). Defaults preserve prior
# behavior. Combined, they push end-to-end AZ affinity (client → NLB node →
# target all in same AZ), eliminating cross-AZ data-transfer cost.
#
# Scope: gateway-api internal/external NLBs only.
#
# Caller responsibility: each NLB target group must have >=1 healthy backend
# in every AZ the NLB serves before disabling cross-zone or pinning DNS to
# `availability_zone_affinity`; otherwise the unbacked AZ drops traffic.

variable "nlb_az_affinity" {
  description = "Per-NLB AZ-affinity overrides for the gateway-api NLBs (gateway_api_internal, gateway_api_external). Unset sub-fields preserve prior module behavior (enable_cross_zone_load_balancing = true, dns_record_client_routing_policy = \"any_availability_zone\")."
  type = object({
    gateway_api_internal = optional(object({
      enable_cross_zone_load_balancing = optional(bool, true)
      dns_record_client_routing_policy = optional(string, "any_availability_zone")
    }), {})
    gateway_api_external = optional(object({
      enable_cross_zone_load_balancing = optional(bool, true)
      dns_record_client_routing_policy = optional(string, "any_availability_zone")
    }), {})
  })
  default  = {}
  nullable = false
  # Note on null handling: the `default = {}` (top-level) plus the
  # `optional(<type>, <default>)` declarations on each sub-object/sub-field
  # together cause Terraform to substitute the declared defaults for any
  # explicit `null` at the corresponding level. `nullable = false` enforces
  # that the observed value of var.nlb_az_affinity is never null but does
  # NOT itself perform the coercion — the defaults do. Net effect: call
  # sites can dereference `var.nlb_az_affinity.X.Y` without null-safety
  # guards. Behavior pinned by tests in tests/nlb-az-affinity.tftest.hcl.
  validation {
    condition = alltrue([
      for nlb in [
        var.nlb_az_affinity.gateway_api_internal,
        var.nlb_az_affinity.gateway_api_external,
      ] : contains(["any_availability_zone", "partial_availability_zone_affinity", "availability_zone_affinity"], nlb.dns_record_client_routing_policy)
    ])
    error_message = "dns_record_client_routing_policy must be one of: any_availability_zone, partial_availability_zone_affinity, availability_zone_affinity"
  }
}

variable "external_cert_arn" {
  description = "ACM certificate ARN for external load balancers."
  type        = string
  default     = null
  validation {
    condition = var.gateway_api_external_enabled ? (
      can(regex("^arn:${data.aws_partition.current.partition}:acm:[a-z0-9-]+:[0-9]{12}:certificate/[A-Za-z0-9\\-]+$", var.external_cert_arn))
    ) : true
    error_message = "A valid ACM certificate ARN must be set in external_cert_arn when an external load balancer is enabled"
  }
}

variable "internal_cert_arn" {
  description = "ACM certificate ARN for internal load balancers (falls back to external_cert_arn). If empty, internal_nlb_acm_arn is used for backwards compatibility."
  type        = string
  default     = ""
  validation {
    condition = var.gateway_api_internal_enabled ? (
      var.internal_cert_arn != "" ||
      var.internal_nlb_acm_arn != "" ||
      can(regex("^arn:${data.aws_partition.current.partition}:acm:[a-z0-9-]+:[0-9]{12}:certificate/[A-Za-z0-9\\-]+$", var.external_cert_arn))
    ) : true
    error_message = "A valid ACM certificate ARN must be set in internal_cert_arn, internal_nlb_acm_arn, or external_cert_arn when an internal load balancer is enabled"
  }
}

variable "gateway_api_crds_enabled" {
  description = "Install Gateway API and AWS LBC CRDs. Must be enabled before gateway_api_external_enabled or gateway_api_internal_enabled."
  type        = bool
  default     = false
}

variable "gateway_api_external_enabled" {
  description = "Create internet-facing ALB and NLB for Gateway API (external, external-nonhttp). Requires gateway_api_crds_enabled = true."
  type        = bool
  default     = false
}

variable "gateway_api_internal_enabled" {
  description = "Create internal ALB and NLB for Gateway API (internal, internal-nonhttp). Requires gateway_api_crds_enabled = true."
  type        = bool
  default     = false
}

variable "gateway_api_external_alb_egress_sg_rules" {
  description = "Replacement outbound rules for the external Gateway API ALB's internet SG. Null inherits empty internet-SG egress and forwarding through the backend SG's VPC ranges. Configure destinations outside those ranges explicitly."
  type = set(object({
    description      = optional(string, "")
    protocol         = string
    from_port        = number
    to_port          = number
    security_groups  = optional(list(string), [])
    cidr_blocks      = optional(list(string), [])
    ipv6_cidr_blocks = optional(list(string), [])
  }))
  default = null

  validation {
    condition = var.gateway_api_external_alb_egress_sg_rules == null ? true : alltrue([
      for rule in var.gateway_api_external_alb_egress_sg_rules : rule == null ? false : (
        length(rule.security_groups) + length(rule.cidr_blocks) + length(rule.ipv6_cidr_blocks) > 0
      )
    ])
    error_message = "Each external ALB egress rule must specify at least one security group, IPv4 CIDR or IPv6 CIDR destination."
  }
}

variable "gateway_api_external_alb_sg_rules" {
  description = "Additional ingress rules for the external Gateway API ALB's backend security group (terraform-aws-alb's backend_ingress_rules — the frontend SG is managed separately via Cloudflare IPs/open_to_all), appended to the module's own defaults — this does not replace them."
  type = list(object({
    description      = optional(string, "")
    protocol         = optional(string, "tcp")
    port             = number
    cidr_blocks      = optional(list(string))
    ipv6_cidr_blocks = optional(list(string))
    security_groups  = optional(list(string))
  }))
  default  = []
  nullable = false

  validation {
    condition = alltrue([
      for r in var.gateway_api_external_alb_sg_rules :
      length(coalesce(r.cidr_blocks, [])) > 0 || length(coalesce(r.ipv6_cidr_blocks, [])) > 0 || length(coalesce(r.security_groups, [])) > 0
    ])
    error_message = "Each rule must specify at least one CIDR block or security group in 'cidr_blocks', 'ipv6_cidr_blocks', or 'security_groups'."
  }
}

variable "gateway_api_internal_alb_default_ipv4_ingress_enabled" {
  description = "Allow HTTPS from 10.0.0.0/8 to the internal Gateway API ALB. Set false with explicit gateway_api_internal_alb_sg_rules to restrict IPv4 clients. VPC IPv6 defaults are preserved."
  type        = bool
  default     = true
  nullable    = false

  validation {
    condition     = var.gateway_api_internal_alb_default_ipv4_ingress_enabled || length(var.gateway_api_internal_alb_sg_rules) > 0
    error_message = "Disabling default IPv4 ingress requires at least one explicit gateway_api_internal_alb_sg_rules rule."
  }
}

variable "gateway_api_internal_alb_sg_rules" {
  description = "Ingress rules appended to the internal Gateway API ALB defaults. Set gateway_api_internal_alb_default_ipv4_ingress_enabled = false to remove the default 10.0.0.0/8 rule. VPC IPv6 defaults are preserved."
  type = list(object({
    description      = optional(string, "")
    protocol         = optional(string, "tcp")
    port             = number
    cidr_blocks      = optional(list(string))
    ipv6_cidr_blocks = optional(list(string))
    security_groups  = optional(list(string))
  }))
  default  = []
  nullable = false

  validation {
    condition = alltrue([
      for r in var.gateway_api_internal_alb_sg_rules :
      length(coalesce(r.cidr_blocks, [])) > 0 || length(coalesce(r.ipv6_cidr_blocks, [])) > 0 || length(coalesce(r.security_groups, [])) > 0
    ])
    error_message = "Each rule must specify at least one CIDR block or security group in 'cidr_blocks', 'ipv6_cidr_blocks', or 'security_groups'."
  }
}

variable "gateway_api_external_nlb_egress_sg_rules" {
  description = "Replacement outbound rules for the external Gateway API NLB. Null allows TCP 5052, 5053, 8080, 8081, 8085 and 8443 to associated VPC IPv4 CIDRs; [] removes outbound rules. Include other target/health-check ports, IPv6 or cross-VPC destinations in explicit overrides."
  type = set(object({
    description      = optional(string, "")
    protocol         = string
    from_port        = number
    to_port          = number
    security_groups  = optional(list(string), [])
    cidr_blocks      = optional(list(string), [])
    ipv6_cidr_blocks = optional(list(string), [])
  }))
  default = null

  validation {
    condition = var.gateway_api_external_nlb_egress_sg_rules == null ? true : alltrue([
      for rule in var.gateway_api_external_nlb_egress_sg_rules : rule == null ? false : (
        length(rule.security_groups) + length(rule.cidr_blocks) + length(rule.ipv6_cidr_blocks) > 0
      )
    ])
    error_message = "Each external NLB egress rule must specify at least one security group, IPv4 CIDR or IPv6 CIDR destination."
  }
}

variable "gateway_api_internal_nlb_egress_sg_rules" {
  description = "Replacement outbound rules for the internal Gateway API NLB. Null allows TCP 5052, 5053, 8080, 8081, 8085 and 8443 to associated VPC IPv4 CIDRs; [] removes outbound rules. Include other target/health-check ports, IPv6 or cross-VPC destinations in explicit overrides."
  type = set(object({
    description      = optional(string, "")
    protocol         = string
    from_port        = number
    to_port          = number
    security_groups  = optional(list(string), [])
    cidr_blocks      = optional(list(string), [])
    ipv6_cidr_blocks = optional(list(string), [])
  }))
  default = null

  validation {
    condition = var.gateway_api_internal_nlb_egress_sg_rules == null ? true : alltrue([
      for rule in var.gateway_api_internal_nlb_egress_sg_rules : rule == null ? false : (
        length(rule.security_groups) + length(rule.cidr_blocks) + length(rule.ipv6_cidr_blocks) > 0
      )
    ])
    error_message = "Each internal NLB egress rule must specify at least one security group, IPv4 CIDR or IPv6 CIDR destination."
  }
}

variable "gateway_api_external_nlb_sg_rules" {
  description = "Additional LB security group ingress rules for the external Gateway API NLB, appended to the module's own defaults (ports 80/443 from Cloudflare IPs) — this does not replace them."
  type = list(object({
    description      = optional(string, "")
    protocol         = optional(string, "tcp")
    port             = number
    cidr_blocks      = optional(list(string))
    ipv6_cidr_blocks = optional(list(string))
    security_groups  = optional(list(string))
  }))
  default  = []
  nullable = false

  validation {
    condition = alltrue([
      for r in var.gateway_api_external_nlb_sg_rules :
      r.cidr_blocks != null || r.ipv6_cidr_blocks != null || r.security_groups != null
    ])
    error_message = "Each rule must specify at least one of 'cidr_blocks', 'ipv6_cidr_blocks', or 'security_groups'."
  }
}

variable "gateway_api_internal_nlb_default_ipv4_ingress_enabled" {
  description = "Allow HTTP/HTTPS from 10.0.0.0/8 to the internal Gateway API NLB. Set false with explicit gateway_api_internal_nlb_sg_rules to restrict IPv4 clients. VPC IPv6 defaults are preserved."
  type        = bool
  default     = true
  nullable    = false

  validation {
    condition     = var.gateway_api_internal_nlb_default_ipv4_ingress_enabled || length(var.gateway_api_internal_nlb_sg_rules) > 0
    error_message = "Disabling default IPv4 ingress requires at least one explicit gateway_api_internal_nlb_sg_rules rule."
  }
}

variable "gateway_api_internal_nlb_sg_rules" {
  description = "Ingress rules appended to the internal Gateway API NLB defaults. Set gateway_api_internal_nlb_default_ipv4_ingress_enabled = false to remove the default 10.0.0.0/8 rules. VPC IPv6 defaults are preserved."
  type = list(object({
    description      = optional(string, "")
    protocol         = optional(string, "tcp")
    port             = number
    cidr_blocks      = optional(list(string))
    ipv6_cidr_blocks = optional(list(string))
    security_groups  = optional(list(string))
  }))
  default  = []
  nullable = false

  validation {
    condition = alltrue([
      for r in var.gateway_api_internal_nlb_sg_rules :
      r.cidr_blocks != null || r.ipv6_cidr_blocks != null || r.security_groups != null
    ])
    error_message = "Each rule must specify at least one of 'cidr_blocks', 'ipv6_cidr_blocks', or 'security_groups'."
  }
}

variable "gateway_api_ext_alb_listeners" {
  description = "Gateway listeners for the external ALB (gw-ext-alb)."
  type        = any
  default = [{
    name     = "https"
    protocol = "HTTPS"
    port     = 443
    tls = {
      mode = "Terminate"
      certificateRefs = [{
        group = ""
        kind  = "Secret"
        name  = "default-cert"
      }]
    }
    allowedRoutes = {
      namespaces = {
        from = "All"
      }
    }
  }]
}

variable "gateway_api_ext_nlb_listeners" {
  description = "Gateway listeners for the external NLB (gw-ext-nlb)."
  type        = any
  default = [
    {
      name     = "tcp"
      protocol = "TCP"
      port     = 80
      allowedRoutes = {
        namespaces = {
          from = "All"
        }
        kinds = [{
          group = "gateway.networking.k8s.io"
          kind  = "TCPRoute"
        }]
      }
    },
    {
      name     = "tls"
      protocol = "TLS"
      port     = 443
      tls = {
        mode = "Terminate"
        certificateRefs = [{
          group = ""
          kind  = "Secret"
          name  = "default-cert"
        }]
      }
      allowedRoutes = {
        namespaces = {
          from = "All"
        }
        kinds = [{
          group = "gateway.networking.k8s.io"
          kind  = "TLSRoute"
        }]
      }
    },
  ]
}

variable "gateway_api_int_alb_listeners" {
  description = "Gateway listeners for the internal ALB (gw-int-alb)."
  type        = any
  default = [{
    name     = "https"
    protocol = "HTTPS"
    port     = 443
    tls = {
      mode = "Terminate"
      certificateRefs = [{
        group = ""
        kind  = "Secret"
        name  = "default-cert"
      }]
    }
    allowedRoutes = {
      namespaces = {
        from = "All"
      }
    }
  }]
}

variable "gateway_api_int_nlb_listeners" {
  description = "Gateway listeners for the internal NLB (gw-int-nlb)."
  type        = any
  default = [
    {
      name     = "tcp"
      protocol = "TCP"
      port     = 80
      allowedRoutes = {
        namespaces = {
          from = "All"
        }
        kinds = [{
          group = "gateway.networking.k8s.io"
          kind  = "TCPRoute"
        }]
      }
    },
    {
      name     = "tls"
      protocol = "TLS"
      port     = 443
      tls = {
        mode = "Terminate"
        certificateRefs = [{
          group = ""
          kind  = "Secret"
          name  = "default-cert"
        }]
      }
      allowedRoutes = {
        namespaces = {
          from = "All"
        }
        kinds = [{
          group = "gateway.networking.k8s.io"
          kind  = "TLSRoute"
        }]
      }
    },
  ]
}

variable "gateway_api_ext_alb_listener_configs" {
  description = "Override LoadBalancerConfiguration listenerConfigurations for the external ALB. When null, defaults to HTTPS:443 with external cert and SSL policy."
  type        = any
  default     = null
}

variable "gateway_api_ext_alb_extra_certificates" {
  description = "Additional ACM certificate ARNs to attach as SNI certificates on the external ALB HTTPS listener, alongside the default certificate. Lets callers add SNI certs without restating listener defaults. Ignored when gateway_api_ext_alb_listener_configs is set (that override wins)."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "gateway_api_ext_nlb_listener_configs" {
  description = "Override LoadBalancerConfiguration listenerConfigurations for the external NLB. When null, defaults to TLS:443 with external cert and SSL policy."
  type        = any
  default     = null
}

variable "gateway_api_int_alb_listener_configs" {
  description = "Override LoadBalancerConfiguration listenerConfigurations for the internal ALB. When null, defaults to HTTPS:443 with internal cert and SSL policy."
  type        = any
  default     = null
}

variable "gateway_api_int_alb_extra_certificates" {
  description = "Additional ACM certificate ARNs to attach as SNI certificates on the internal ALB HTTPS listener, alongside the default certificate. Lets callers add SNI certs without restating listener defaults. Ignored when gateway_api_int_alb_listener_configs is set (that override wins)."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "gateway_api_int_nlb_listener_configs" {
  description = "Override LoadBalancerConfiguration listenerConfigurations for the internal NLB. When null, defaults to TLS:443 with internal cert and SSL policy."
  type        = any
  default     = null
}

variable "gateway_api_lb_name_prefix" {
  description = "Prefix for Gateway API load balancer names. Defaults to cluster_name. Override when cluster_name is too long to fit within the 32-char AWS LB name limit (prefix + suffix like '-gw-ext-alb' must be <= 32)."
  type        = string
  default     = null

  validation {
    condition     = var.gateway_api_lb_name_prefix == null || try(length(var.gateway_api_lb_name_prefix) <= 21 && can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.gateway_api_lb_name_prefix)), false)
    error_message = "gateway_api_lb_name_prefix must be <= 21 characters (to fit 32-char LB name limit with suffix) and contain only lowercase alphanumeric characters or hyphens."
  }
}

variable "ebs_csi_metadata_sources" {
  description = "Comma-separated metadata sources for the aws-ebs-csi-driver node plugin, rendered as node.metadataSources. Defaults to kubernetes because every cluster runs at IMDS hop limit 1, where the driver's own default order (imds then kubernetes) always fails the imds attempt first and costs a 5s timeout plus one error log per node start (INFRA-7097). Set to null to send no configuration and let the driver use its own default, which is only meaningful on a cluster at hop limit 2 or higher. Valid tokens: imds, kubernetes, metadata-labeler."
  type        = string
  default     = "kubernetes"

  # Deliberately stricter than the driver: it splits the value as CSV without
  # trimming, so "imds, kubernetes" reaches it as the token " kubernetes" and the
  # node plugin refuses to start. Rejecting the space here keeps that a plan-time
  # error rather than a crash-looping DaemonSet.
  validation {
    condition     = var.ebs_csi_metadata_sources == null || try(alltrue([for source in split(",", var.ebs_csi_metadata_sources) : contains(["imds", "kubernetes", "metadata-labeler"], source)]), false)
    error_message = "ebs_csi_metadata_sources must be a comma-separated list of imds, kubernetes or metadata-labeler, with no spaces."
  }
}

variable "gateway_api_helm_enabled" {
  description = "Install Gateway API CRDs, the AWS Load Balancer Controller and Gateway resources with Helm on a new cluster."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.gateway_api_helm_enabled || (var.kubernetes_provider_enabled && var.gateway_api_crds_enabled && var.aws_load_balancer_iam_role_enabled)
    error_message = "Gateway Helm installation requires the Kubernetes provider, Gateway API CRDs and the AWS Load Balancer Controller IAM role."
  }
}
