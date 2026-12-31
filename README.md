# terraform-aws-eks

- [Description](#description)
- [How to release](#how-to-release)
- [Breaking changes](#breaking-changes)
- [Supported versions](#supported-versions)
- [Examples](#examples)
  - [Minimal](#minimal)
  - [Managed node group capacity](#managed-node-group-capacity)
  - [Internal Load Balancer](#internal-load-balancer)
  - [Static AutoScalingGroup](#static-autoscalinggroup)
  - [Private SubNets](#private-subnets)
  - [Additional Security Group Rules](#additional-security-group-rules)
  - [Associate access policies with access entries](#associate-access-policies-with-access-entries)
    - [AWS EKS Cluster Policies](#aws-eks-cluster-policies)
- [Datadog](#datadog)
  - [Monitoring](#monitoring)
- [Amazon EFS CSI driver](#amazon-efs-csi-driver)
- [Terraform tips and tricks](#terraform-tips-and-tricks)
  - [Cluster create](#cluster-create)
  - [Cluster update](#cluster-update)
  - [Cluster remove](#cluster-remove)
- [Requirements](#requirements)
- [Providers](#providers)
- [Modules](#modules)
- [Resources](#resources)
- [Inputs](#inputs)
- [Outputs](#outputs)

## Description

This module is used to create an EKS cluster on AWS with the support of the `vpc`
and `sso-roles` modules.

### ConfigMaps

Use `config_maps` to manage non-secret configuration in existing namespaces using
the module's Kubernetes provider. The map keys are Terraform instance identifiers;
keep them stable. Values are stored in Terraform state. Namespaces must already
exist. Disabling `kubernetes_provider_enabled` removes these resources from the
configuration, so review the resulting plan before applying it.

```hcl
config_maps = {
  signup = {
    name      = "application-config"
    namespace = "signup-service-app"
    data      = { FEATURE_ENABLED = "true" }
  }
}
```

## How to release

New releases are created automagically by [Release Drafter GH action](https://github.com/worldcoin/terraform-aws-eks/actions/workflows/release.yml).

Type of release bump is made of commits (tags feat/bugfix/etc...).

Release is created as draft, so you have to edit it manually and change it to final.

## Breaking changes

### Dedicated Datadog provider for cluster reachability tests

When upgrading from v16, pass both Datadog configurations to every EKS module call,
including clusters with monitoring disabled. Terraform checks provider aliases
before evaluating resource counts. Merge these entries into any existing
`providers` map and keep the other provider mappings.

```hcl
# Inside the calling module "eks" block
providers = {
  datadog            = datadog
  datadog.synthetics = datadog.synthetics
}
```

Configure `datadog.synthetics` in the root module with a service access token
that can read Synthetics locations and manage tests. Keep the default Datadog
provider for other monitors. Upgrade one workspace at a time, starting with
a dev cluster with external monitoring enabled. Verify the plan preserves
the existing test and confirm successful reads in Audit Trail before proceeding
to stage and production. To roll back, restore the previous module pin and
provider mappings together. Keep the root alias until the rollback has applied.

### Version 12.0.0 - Traefik load balancers removed

The Traefik external ALB, internal NLB and their Kubernetes namespaces, Services,
Ingress and node security group rules have been removed. Gateway API load balancers
(`gateway_api_*`) are the only load balancers managed by the module.

Removed inputs (delete them from the module call when bumping):
`external_alb_enabled`, `internal_nlb_enabled`, `traefik_cert_arn` (use `external_cert_arn`),
`traefik_nlb_service_ports`, `internal_nlb_service_ports`, `extra_nlb_listeners`,
`alb_additional_node_ports`, `acm_extra_arns`, `wafv2_arn` (attach WAF to
`gateway_api_external_alb_arn` instead).

Removed outputs: `alb_dns_name`, `alb_arn`, `alb_dns_names`, `alb_arns`,
`nlb_dns_names`, `nlb_zone_ids`, `nlb_arns`. Use the corresponding `gateway_api_*`
DNS name and ARN outputs for Gateway API load balancers. There is no Gateway API
NLB zone-ID output. For a Route 53 alias, look up the Gateway NLB by its ARN with
the `aws_lb` data source and use its `zone_id`.

**Migration:** clusters must already run with `external_alb_enabled = false` and
`internal_nlb_enabled = false` and have no Traefik load balancers in state. On such
clusters the bump plans no Traefik changes. A cluster that still has a Traefik ALB/NLB
must tear it down on a 11.x release first; bumping directly would destroy it.

### Karpenter 1.15 controller IAM

The controller role allows `ec2:DescribeInstance*` rather than only the four
previously enumerated instance-description actions. This includes the
instance-description APIs needed by newer Karpenter controllers. The existing
`iam:ListInstanceProfiles` permission remains unchanged. Apply and verify the
updated controller IAM policy on each cluster before upgrading its Karpenter
chart; a module release alone does not change deployed permissions.

### Karpenter spot interruption EventBridge rules are now per-cluster

The spot interruption EventBridge rules (`aws_cloudwatch_event_rule.spot_aws_health`
and `aws_cloudwatch_event_rule.spot_aws_ec2`) are now named per-cluster:
`spot-aws-health-${cluster_name}` and `spot-aws-ec2-${cluster_name}`. Previously
they used the fixed regional names `spot-aws-health` / `spot-aws-ec2`, which two
clusters in the same AWS account and region shared and fought over from separate
Terraform states.

**Migration for existing clusters:** the Terraform resource addresses are unchanged
(only the `name` attribute changed), so no state surgery is required — a normal
`terraform apply` replaces each rule and its target in place. EventBridge rule
replacement is a destroy-then-create; expect a brief (few-second) window during the
apply where spot interruption events for that cluster are not delivered to its SQS
queue. Run the apply during a maintenance window if that matters for the cluster.

After migration, each cluster owns its own rules, so creating or destroying one
cluster no longer affects spot interruption handling for another cluster in the same
account/region. The previous manual `terraform state rm` workaround during cluster
removal is no longer needed and has been removed from the removal steps below.

### Version 10.0.0 - Kubernetes Resource Type Migration

Version 10.0.0 introduces a breaking change due to upgrading deprecated `kubernetes_*` resources to their `kubernetes_*_v1` counterparts. This affects the following resources:

- `kubernetes_namespace` → `kubernetes_namespace_v1`
- `kubernetes_service` → `kubernetes_service_v1`
- `kubernetes_secret` → `kubernetes_secret_v1`
- `kubernetes_storage_class` → `kubernetes_storage_class_v1`

**Why `moved` blocks don't work:**

Terraform's `moved` block cannot be used for this migration because the Kubernetes provider does not support moving resource state across different resource types:

```
Error: Move Resource State Not Supported

The "kubernetes_storage_class_v1" resource type does not support moving resource state across resource types.
```

**Suggested Solution:**

Add the following `removed` and `import` blocks to your root module (e.g., `state.tf`) to migrate resources without destroying them:

```terraform
# Remove old resource from state without destroying it
removed {
  from = module.eks_security.kubernetes_storage_class.gp3

  lifecycle {
    destroy = false
  }
}
# Import existing storage class into new resource type
import {
  to = module.eks_security.kubernetes_storage_class_v1.gp3[0]
  id = "gp3"
}
```

> After successful migration (`terraform apply`), you can remove the `removed` and `import` blocks from your configuration.

### Version 4.0 - Authentication Mode Change

Version 4.0 introduces an authentication mode change from CONFIG_MAP to API_AND_CONFIG_MAP. This change requires manual intervention to update the clusters. The following steps should be taken to update the clusters:

```
aws eks update-cluster-config --name CLUSTER_NAME --access-config authenticationMode=API_AND_CONFIG_MAP --region AWS_REGION
```

This will change the authentication mode to API_AND_CONFIG_MAP, and the next terraform plan/apply will work as expected.

## Supported versions

The module is currently supporting the following versions of Kubernetes:

- 1.32,
- 1.33,
- 1.34,
- 1.35,
- 1.36,

> [!NOTE]
> Default version for EKS Cluster is 1.36.

## GitHub deployment access

`github_deploy_cluster_admin_enabled` defaults to `true` for compatibility.
Set it to `false` to remove the module's default `github-deploy` administrator
mapping from `aws-auth`. Provision and verify a separate trusted platform
deployment identity and the application's namespace-scoped access before disabling
the mapping. Use `extra_role_mapping` for an explicitly trusted platform identity
and `access_entries` for namespace-scoped application policies.

This setting only removes the default mapping. Additional `extra_role_mapping`
entries, EKS access-policy associations and Kubernetes bindings remain additive
and must be checked separately. It does not change IAM policies or OIDC trust.

## Additional namespace creators

Set `namespace_creator_groups = ["otto-namespace-creators"]` to bind dedicated
Kubernetes groups to the existing `NamespaceCreator` ClusterRole. The module uses
its existing Kubernetes provider and creates one `eks-namespace-creators`
ClusterRoleBinding. An empty list (the default), explicit null, or
`kubernetes_provider_enabled = false` creates no binding.

The existing ClusterRole must be supplied by kube-ops and grant only namespace
creation. This binding does not grant membership in the `NamespaceCreator` group
or inherit that group's additional Gateway API bindings. Assign the dedicated
groups to the relevant IAM principals separately, including any identity-module
access entries. Namespace creation remains cluster-wide; this does not grant
updates or deletes of existing namespaces.

## Examples

### Minimal

A minimal example of how to use this module.

```terraform
module "eks" {
    source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
    cluster_name = local.cluster_name
    region       = var.region

    vpc_config = module.vpc.config

    extra_role_mapping = module.sso_roles.default_mappings

    datadog_api_key     = var.datadog_api_key
    external_cert_arn   = var.external_cert_arn
    alb_logs_bucket_id  = module.region.alb_logs_bucket_id
}
```

### Managed node group capacity

Set the managed node group size explicitly when cluster services need more capacity:

```hcl
eks_node_group = {
  arch         = "amd64"
  types        = ["t3a.large"]
  min_size     = 3
  desired_size = 3
  max_size     = 3
}
```

Omitted sizes retain the existing defaults: minimum 1, desired 2, maximum 2.
Changing only these sizes updates the existing node group. Increasing its size
adds capacity without replacing the existing nodes, provided the reviewed plan
contains no other node group or launch template changes.

### Internal Load Balancer

Example of Internal load balancer setup

```terraform
module "eks" {
    source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
    cluster_name = local.cluster_name
    region       = var.region

    vpc_config = module.vpc.config

    extra_role_mapping = module.sso_roles.default_mappings

    datadog_api_key     = var.datadog_api_key
    external_cert_arn   = var.external_cert_arn
    alb_logs_bucket_id  = module.region.alb_logs_bucket_id

    gateway_api_crds_enabled     = true
    gateway_api_internal_enabled = true
    internal_cert_arn            = module.acm.cert_arn
}
```

### Static AutoScalingGroup

Example off using Static Auto Scaling Group

```terraform
module "eks" {
  source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
  cluster_name = local.cluster_name
  region       = var.region

  vpc_config           = module.vpc.config
  extra_role_mapping   = module.sso_roles.default_mappings
  environment          = var.environment
  external_cert_arn    = module.acm_v3.cert_arn
  datadog_api_key      = var.datadog_api_key
  alb_logs_bucket_id   = module.region.alb_logs_bucket_id
  monitoring_enabled   = false

  static_autoscaling_group = {
    size = 8
    arch = "arm64"
    type = "m7g.16xlarge"
  }
}
```

### Private SubNets

Example of using private subnets for the internal Gateway API NLB

```terraform
module "eks" {
  source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
  cluster_name = local.cluster_name
  region       = var.region

  vpc_config                           = module.vpc.config
  extra_role_mapping                   = module.sso_roles.default_mappings
  environment                          = var.environment
  external_cert_arn                    = module.acm_v3.cert_arn
  datadog_api_key                      = var.datadog_api_key
  alb_logs_bucket_id                   = module.region.alb_logs_bucket_id
  monitoring_enabled                   = false
  gateway_api_crds_enabled             = true
  gateway_api_internal_enabled         = true
  use_private_subnets_for_internal_nlb = true
}
```

### Additional Security Group Rules

Example of using `additional_security_group_rules` to add rules to the node security group and `additional_cluster_security_group_rules` for the cluster security group.

```terraform
module "eks" {
  source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
  cluster_name = local.cluster_name
  region       = var.region

  environment        = var.environment
  vpc_config         = module.vpc.config
  extra_role_mapping = module.sso_roles.default_mappings

  external_cert_arn = module.acm.cert_arn

  datadog_api_key    = var.datadog_api_key
  alb_logs_bucket_id = module.region.alb_logs_bucket_id

  monitoring_notification_channel = "@slack-TFH-infrastructure-alerts-stage"

  # Add rules to the NODE security group
  additional_security_group_rules = [
    {
      type        = "ingress"
      from_port   = 0
      to_port     = 0
      protocol    = "-1"
      description = "Allow all ingress traffic from specific CIDR blocks"
      cidr_blocks = ["10.100.0.0/16", "192.168.0.0/24"]
    },
    {
      type                          = "ingress"
      from_port                     = 0
      to_port                       = 0
      protocol                      = "-1"
      description                   = "Allow all ingress traffic from the cluster security group"
      source_cluster_security_group = true
    }
  ]

  # Add rules to the CLUSTER security group
  additional_cluster_security_group_rules = [
    {
      type                       = "ingress"
      from_port                  = 0
      to_port                    = 0
      protocol                   = "-1"
      description                = "Allow all ingress traffic from the node security group"
      source_node_security_group = true
    }
  ]
}
```

### Associate access policies with access entries

The `access_entries` input allows you to associate access policies with access entries. The `access_entries` input is a map where the key is the name of the access entry and the value is a map with the following keys:

```terraform
module "eks" {
  source       = "git@github.com:worldcoin/terraform-aws-eks?ref=v12.0.0"
  cluster_name = local.cluster_name
  region       = var.region

  vpc_config = module.vpc.config

  extra_role_mapping = module.sso_roles.default_mappings

  datadog_api_key     = var.datadog_api_key
  external_cert_arn   = var.external_cert_arn
  alb_logs_bucket_id  = module.region.alb_logs_bucket_id

  access_entries = {
    # example with cluster access with default AmazonEKSAdminPolicy
    applicationA = {
      principal_arn     = "arn:aws:iam::507152310572:role/github-deployment-applicationA"
      access_scope_type = "cluster"
    }
    # example with namespace access
    applicationB = {
      principal_arn           = "arn:aws:iam::507152310572:role/github-deployment-applicationB"
      access_scope_namespaces = ["applicationB"]
    }
    # example with policy AmazonEKSClusterAdminPolicy access
    applicationC = {
      principal_arn           = "arn:aws:iam::507152310572:role/github-deployment-applicationC"
      access_scope_type       = "cluster"
      policy_arn              = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
    }
  }
}
```

Once the policy_arn is not specified, the default AmazonEKSAdminPolicy is used.

#### AWS EKS Cluster Policies

Most common used AWS policies for EKS clusters:

- AmazonEKSClusterAdminPolicy: This policy grants administrator access to a cluster and is equivalent to the RBAC cluster-admin role with star permissions on everything.
- AmazonEKSAdminPolicy: This policy is equivalent to the RBAC admin role. It provides broad permissions to resources, typically scoped to a specific namespace. It is somewhat restricted when it comes to modifying namespace configurations or affecting other namespaces. This policy is designed to support namespace-based multi-tenancy. If you want an IAM principal to have a more limited administrative scope, consider using AmazonEKSAdminPolicy instead of AmazonEKSClusterAdminPolicy.
- AmazonEKSEditPolicy: This policy grants access to edit most Kubernetes resources, usually within a specific namespace. It allows reading secrets and editing resources, but it should not serve as a security boundary, as there are several possible privilege escalation paths to AmazonEKSClusterAdminPolicy.
- AmazonEKSViewPolicy: Grants access to list and view most Kubernetes resources, typically within a namespace. This policy is read-only and does not allow modification of resources. It is useful for monitoring and auditing purposes.

In summary, AmazonEKSClusterAdminPolicy provides the highest level of access, while AmazonEKSAdminPolicy and AmazonEKSEditPolicy offer more restricted, namespace-scoped permissions.

If you need specyfic access to the cluster, you can list the available AWS Polivies via aws cli:

```
aws eks list-access-policies --output table --region us-east-1
```

## EKS control plane log archive

The cluster's CloudWatch control plane log group is forwarded to the
security-prod destination in the cluster Region by default. To disable it:

```hcl
audit_logs = {
  enabled = false
}
```

The regional destination must be deployed before applying this module. Set
`audit_logs.destination_arn` to use a different destination in the same Region.
The module creates a source-account role for organization-scoped destinations.
CloudWatch Logs may assume it only for the cluster's log group, and its
`logs:PutLogEvents` permission is limited to that group's log streams.
All enabled control plane categories, including audit logs, are forwarded with
the source account and Region fields. Records are not filtered by JSON validity.
The destination stores the original compressed CloudWatch envelopes in S3.

An omitted or null configuration enables forwarding. Accounts without access to
the default destination must configure an authorized destination or disable
forwarding.

Callers must remove the `vector_audit_*` inputs before using this version. Verify
central archive delivery before applying the removal of per-cluster Firehose
streams, subscription filters and their IAM roles. Vector Agent application log
permissions are configured separately through `vector_s3_bucket_arns`.

## Datadog

The module is creating a DataDog integration secret for the [apiKeyExistingSecret](https://github.com/DataDog/helm-charts/blob/main/charts/datadog/values.yaml#L38) of the DataDog helm chart.

### Nitro Enclaves

Example with basic enclave support:

```terraform
module "eks" {
  source = "git@github.com:worldcoin/terraform-aws-eks?ref=v7.11.0"
  
  # ... other configuration ...
  
  # Enable basic enclave support (legacy)
  enclaves               = true
  enclaves_instance_type = "m7a.4xlarge"
  enclaves_autoscaling_group = {
    size     = 2
    min_size = 1
    max_size = 4
  }
  enclaves_cpu_allocation    = "8"
  enclaves_memory_allocation = "8192"
}
```

### Enclave Tracks (Multi-Version Support)

Example with enclave tracks for running multiple versions simultaneously:

```terraform
module "eks" {
  source = "git@github.com:worldcoin/terraform-aws-eks?ref=v7.11.0"
  
  # ... other configuration ...
  
  # Multiple enclave tracks for different versions
  enclave_tracks = {
    v1 = {
      autoscaling_group = {
        size     = 3  # Spreads across AZs
        min_size = 3
        max_size = 9
      }
      instance_type     = "m7a.4xlarge"
      cpu_allocation    = "8"
      memory_allocation = "8192"
    }
    
    v2 = {
      autoscaling_group = {
        size     = 1
        min_size = 0
        max_size = 3
      }
      instance_type = "m7a.2xlarge"
      # Uses default cpu/memory allocation if not specified
    }
  }
}
```

Each track creates:

- Dedicated ASG with nodes spread across availability zones
- Node labels: `enclave.tools/track=<track_name>`
- Node taints: `enclave.tools/track=<track_name>:NoSchedule`

Deploy workloads to specific tracks using nodeSelector:

```yaml
nodeSelector:
  aws-nitro-enclaves-k8s-dp: enabled
  enclave.tools/track: "stable"

tolerations:
  - key: "enclave"
    operator: "Exists"
    effect: "NoExecute"
```

For detailed enclave tracks documentation, see [ENCLAVE_TRACKS.md](./ENCLAVE_TRACKS.md).

### Monitoring

Monitoring the cluster using Datadog is also included, enabled by default, by using [terraform-datadog-kubernetes](https://github.com/kabisa/terraform-datadog-kubernetes).

## Amazon EFS CSI driver

The module comes with the IAM role for [Amazon EFS CSI driver](https://docs.aws.amazon.com/eks/latest/userguide/efs-csi.html), and can be enabled using `efs_csi_driver_enabled` variable. Also with the role, it will create an instance of Elastic File System (EFS) and mount it to the cluster as a StorageClass named `efs`.

The file system policy permits NFS client access through mount targets and requires TLS. It preserves POSIX/root access without requiring IAM-authenticated mounts; network access remains restricted to the EKS node security group. Existing clients must use TLS before upgrading to a module version with this policy. This policy does not replace application-level POSIX permissions or provide per-application IAM isolation.

## Terraform tips and tricks

### Gateway API

The module manages Gateway API CRDs, GatewayClass, LoadBalancerConfiguration, and Gateway resources via `kubernetes_manifest`.
Due to a [known provider limitation](https://github.com/hashicorp/terraform-provider-kubernetes/issues/1782), `kubernetes_manifest` requires the API server to be reachable and CRDs to be registered during `plan` — not just `apply`.

This means enabling Gateway API on a new cluster requires **3 applies**:

| Apply | What changes | What happens |
|-------|-------------|--------------|
| 1     | `kubernetes_provider_enabled = true` | Cluster + AWS infra + basic K8s resources (namespaces, storage class, aws-auth, etc.) |
| 2     | `gateway_api_crds_enabled = true` | Gateway API + AWS LBC CRDs installed |
| 3     | `gateway_api_external_enabled = true` and/or `gateway_api_internal_enabled = true` | GatewayClass + Gateway + LoadBalancerConfiguration |

**Example (final state):**

```terraform
module "eks" {
  source = "git@github.com:worldcoin/terraform-aws-eks?ref=vX.Y.Z"

  cluster_name = "my-cluster-us-east-1"
  region       = "us-east-1"
  environment  = "dev"

  vpc_config         = module.vpc.config
  extra_role_mapping = module.sso_roles.default_mappings
  datadog_api_key    = var.datadog_api_key
  alb_logs_bucket_id = module.region.alb_logs_bucket_id

  external_cert_arn = module.acm.cert_arn
  internal_cert_arn = module.acm.cert_arn

  gateway_api_crds_enabled     = true
  gateway_api_external_enabled = true
  gateway_api_internal_enabled = true
}
```

**Migrating from ArgoCD Helm charts:**

For clusters currently using the `gateway-api-crds`, `gateway-api-external`, and `gateway-api-internal` Helm charts, see [`imports-gateway-api.tf.example`](./imports-gateway-api.tf.example) for import blocks that enable zero-downtime migration.

1. Copy `imports-gateway-api.tf.example` to your root module
2. Replace `module.eks` with your module name
3. `terraform apply` — imports existing resources
4. Remove the gateway-api-* Helm charts from ArgoCD
5. Delete the import file

#### Upgrading to AWS Load Balancer Controller 3.8.0

This module bundles Gateway API 1.6.0 (experimental) and the three AWS Gateway CRDs from controller 3.8.0. The experimental bundle keeps serving existing TCPRoute, TLSRoute and UDPRoute manifests at `v1alpha2`. AWS Gateway CRDs store `v1` and still serve the module's `v1beta1` configurations.

1. On a dev cluster, pause automatic sync of the old controller Application if it also manages the AWS Gateway CRDs. Confirm that the bootstrap will keep it paused during the upgrade.
2. Review the Terraform plan for in-place CRD updates, the new XBackend CRD and the controller IAM permission. Stop if existing CRDs, Gateways or load balancers would be replaced. After the module upgrade, verify that the CRDs are Established and the API server serves the expected versions.
3. Sync the matching 3.8.0 chart, verify healthy targets and HTTP/TLS traffic, then restore automatic sync. Test reconciliation against an existing load balancer because the default IAM guard denies load balancer creation and deletion.

For rollback, keep the upgraded CRDs and IAM permission. Prevent the older chart from reverting the AWS Gateway CRDs before rolling back the controller. Removing a stored API version requires a separate storage migration.

#### Gateway TLS and HSTS defaults

`external_tls_listener_version` and `internal_tls_listener_version`:

| Value | Security policy |
|-------|-----------------|
| `"1.3"` (default) | `ELBSecurityPolicy-TLS13-1-3-PQ-2025-09` |
| `"1.2"` | `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09` |

- External ALBs replace target HSTS with `max-age=31536000`; customize with `external_alb_hsts_header_value`.
- `null` uses the default; `""` resets insertion. Serve `"max-age=0"` to clear returning clients' cached HSTS before resetting or downgrading.
- Internal ALBs and NLBs omit HSTS. Full listener overrides replace these defaults.

#### External Gateway ALB egress

`gateway_api_external_alb_egress_sg_rules` replaces the internet SG's outbound
rules. Omitted or `null` overrides inherit empty internet-SG egress and rely on
the attached backend SG's VPC IPv4 and IPv6 egress. Callers do not need to set
`[]` routinely; explicit empty rules have the same effect.

This narrows the previous unrestricted IPv4 default. Verify target and health-check
destinations, secondary CIDRs, cross-VPC targets and external authentication
endpoints before adoption. Use explicit rules for destinations outside the backend
SG's ranges. Backend SG egress remains all-port within those ranges. Validate the
exact candidate through a dev consumer PR/TFE before release, then remove routine
caller overrides.

#### Gateway NLB egress

`gateway_api_external_nlb_egress_sg_rules` and
`gateway_api_internal_nlb_egress_sg_rules` independently replace NLB outbound
rules. Omitted or `null` overrides allow TCP ports **5052, 5053, 8080, 8081,
8085 and 8443** to the VPC's associated IPv4 CIDRs, with one exact-port rule per
port. These defaults cover common Gateway backends and separate health-check
ports. Other ports or protocols require an explicit override.

Explicit overrides replace the entire default, so include all required target
and health-check traffic alongside any IPv6 or cross-VPC destination exceptions.
Crypto workloads must configure their TCP 8453, 8545 or 9843 destinations in
their EKS module calls. An explicit `[]` removes all outbound rules and prevents
forwarding; do not use it merely because an NLB currently has no routes.
PrivateLink inbound enforcement is unchanged.

This narrows the previous VPC-wide all-port default. Inventory target and
health-check ports and destination coverage before adopting the release, and
validate the exact candidate through a dev consumer PR/TFE before release.
Only remove caller overrides whose traffic is covered by these defaults.

#### Restricting internal IPv4 ingress

Internal Gateway API load balancers allow `10.0.0.0/8` by default (ALB: TCP/443;
NLB: TCP/80 and TCP/443). Custom security group rules are additive. To replace
the broad IPv4 defaults, configure explicit client rules and disable the defaults
independently for each load balancer:

```hcl
gateway_api_internal_alb_default_ipv4_ingress_enabled = false
gateway_api_internal_alb_sg_rules = [{
  description = "Allow HTTPS from approved client VPC"
  port        = 443
  cidr_blocks = ["10.0.160.0/20"]
}]

gateway_api_internal_nlb_default_ipv4_ingress_enabled = false
gateway_api_internal_nlb_sg_rules = [{
  description = "Allow HTTPS from approved PrivateLink client VPC"
  port        = 443
  cidr_blocks = ["10.245.0.0/16"]
}]
```

Both switches default to `true`, including when explicitly passed `null`.
VPC IPv6 defaults remain enabled. Disabling an IPv4 default requires at least
one explicit rule for that load balancer; an empty dynamic ingress block does
not reliably remove existing rules in the underlying security group resource.

For existing clusters, add and apply the explicit rules first, then disable the
IPv4 defaults in a separate apply. Review plans for SG ingress changes only,
without replacing the LB or SG. Test every required client path after each apply.
For PrivateLink with inbound SG enforcement enabled, allow the actual client IP
ranges, including any required clients outside the endpoint VPC; allowing only
the provider VPC or endpoint interface IPs is insufficient.

### Cluster create

### Cluster update

> [!NOTE]
> Starting with version 7.6.0, specifying the AWS region via the `region` input variable is required.
> Users must provide a valid region string (lowercase letters and digits, optionally separated by single hyphens), for example `us-east-1`.

General steps to update EKS cluster:

- check AWS documentation about [EKS cluster update procedure](https://docs.aws.amazon.com/eks/latest/userguide/update-cluster.html)

- update information about addons versions in repository [teraform-aws-eks](https://github.com/worldcoin/terraform-aws-eks/blob/main/cluster-addons.tf#L1-L55) and release new module version

```hcl
locals {
  # https://docs.aws.amazon.com/eks/latest/userguide/pod-id-agent-setup.html
  # aws eks describe-addon-versions --addon-name eks-pod-identity-agent | jq '.addons[0].addonVersions[0]'
  eks_pod_identity_agent_version = {
    "1.29" = "v1.3.5-eksbuild.2"
    "1.30" = "v1.3.5-eksbuild.2"
    "1.31" = "v1.3.5-eksbuild.2"
    "1.32" = "v1.3.5-eksbuild.2"
  }
}
```

- upgrade addons for EKS clusters, by bump version of module [teraform-aws-eks](https://github.com/search?q=repo%3Aworldcoin%2Finfrastructure+terraform-aws-eks%3Fref%3D&type=code) to the latest release

```git
diff --git a/internal-tools/dev/us-east-1/eks.tf b/internal-tools/dev/us-east-1/eks.tf
index a95261645..9cf8d04b9 100644
--- a/internal-tools/dev/us-east-1/eks.tf
+++ b/internal-tools/dev/us-east-1/eks.tf
@@ -14,7 +14,7 @@ module "acm" {
 }

 module "eks" {
-  source = "git@github.com:worldcoin/terraform-aws-eks?ref=v4.4.2"
+  source = "git@github.com:worldcoin/terraform-aws-eks?ref=v4.5.0"

   cluster_name       = format("tools-%s-%s", var.environment, data.aws_region.current.region)
   cluster_version    = "1.32"
```

- upgrade EKS control plane, by bump version in variable [cluster_version](https://github.com/search?q=repo%3Aworldcoin%2Finfrastructure%20cluster_version&type=code) for each cluster

```git
--- a/internal-tools/dev/us-east-1/eks.tf
+++ b/internal-tools/dev/us-east-1/eks.tf
@@ -17,7 +17,7 @@ module "eks" {
   source = "git@github.com:worldcoin/terraform-aws-eks?ref=v4.5.0"

   cluster_name       = format("tools-%s-%s", var.environment, data.aws_region.current.region)
-  cluster_version    = "1.31"
+  cluster_version    = "1.32"
   environment        = var.environment
   vpc_config         = module.vpc.config
   extra_role_mapping = module.sso_roles.default_mappings
```

> [!NOTE]
> The control plane can only be updated by +1 version!!!

> [!NOTE]
> Repeat this step many times to get right EKS cluster version

- observe node group rotation, after upgrade control-plane/launch-template/AMIs not always it is done automatically. From time to time manual operation is required here to kill pods with pdb/annotations.

> [!NOTE]
> Kubelet compatibility is +3 versions, and node group rotation is not always required and can be done once in the end

> [!NOTE]
> Please be carefull with EKS crypto nodes rotation, and don't do this without information on slack channel #planned-outages
> Alternative approche is to leave them with status `Read/SchedulingDisabled` and wait when they rotate with apps deployment

- schedule `start-instance-refresh` for node group used to keep infrastructure pods

```bash
aws autoscaling start-instance-refresh --auto-scaling-group-name eks-node-tools-dev-us-east-1 --region us-east-1 --profile wld-internal-tools-dev --output json
```

- observe `describe-instance-refreshes` for node group used to keep infrastructure pods

```bash
aws autoscaling describe-instance-refreshes --auto-scaling-group-name eks-node-tools-dev-us-east-1 --region us-east-1 --profile wld-internal-tools-dev --output json
```

#### Before version 4.2.0

Manual upgrade is required with below command, and `terraform apply` after execution.

```bash
aws eks update-cluster-version --region ... --name ... --kubernetes-version 1.29
```

#### After version 4.2.0

Works like a charm without of any manual operation. Just plan/apply workspace with TFE.

### Cluster remove

To remove the cluster you have to:

1. Strip finalizers from Gateway API Gateways:

   ```bash
   # Gateway API Gateways live in kube-system and carry finalizers that block CRD/LB deletion.
   # Check which exist first: kubectl get gateway -A. Not all four may be present.
   kubectl -n kube-system delete gateway gw-ext-alb gw-ext-nlb gw-int-alb gw-int-nlb --wait=false 2>/dev/null || true
   kubectl -n kube-system patch gateway gw-ext-alb -p '{"metadata":{"finalizers":null}}' --type=merge 2>/dev/null || true
   kubectl -n kube-system patch gateway gw-ext-nlb -p '{"metadata":{"finalizers":null}}' --type=merge 2>/dev/null || true
   kubectl -n kube-system patch gateway gw-int-alb -p '{"metadata":{"finalizers":null}}' --type=merge 2>/dev/null || true
   kubectl -n kube-system patch gateway gw-int-nlb -p '{"metadata":{"finalizers":null}}' --type=merge 2>/dev/null || true
   ```

1. Set these flags, the module will remove every usage of the Kubernetes provider and allow
   you to remove the cluster module without any errors. Setting `enable_deletion_protection = false`
   disables deletion protection on the Gateway API NLB/ALB load balancers so they can be removed by Terraform.

   ```yaml
   efs_csi_driver_enabled      = false
   kubernetes_provider_enabled = false
   enable_deletion_protection  = false
   ```

1. If above PR `apply` fails (possible reasons: race condition - `aws_auth` removed too soon, or Gateway API CRDs/Gateways timing out due to remaining finalizers), remove the affected `kubernetes_*` resources from state and rerun `apply`:

   ```bash
   terraform state list |grep kubernetes_

   terraform state rm ...
   ```

1. Remove module invocation to finally delete cluster itself.

1. If above PR `apply` fails on deleting autoscaling groups or security groups, check for leftover EC2 instances (terminate them and rerun `apply`) or other security groups referencing the cluster SGs via ingress/egress rules (remove the referencing rules and rerun `apply`).

> **See also:** [`docs/EKS_CLUSTER_REMOVAL.md`](https://github.com/worldcoin/infrastructure/blob/main/docs/EKS_CLUSTER_REMOVAL.md) in `worldcoin/infrastructure` for a more detailed runbook including pre-steps, failure mode troubleshooting, and workspace-specific guidance.

## AWS European Sovereign Cloud

Generated IAM, KMS and EKS access ARNs use the current AWS partition. The
namespace-admin access policy default is resolved in the resource so an
omitted `access_entries[*].policy_arn` also works in `aws-eusc`. Explicit
policy ARNs retain their existing behavior.
An explicitly empty policy ARN is rejected and never selects the default.

Commercial defaults are unchanged. Outside the commercial partition, provide
same-partition DockerHub cache and Vector bucket ARNs. The cache policy does
not create a cache or copy images across partitions. Pass `[]` for Vector only
when the collector is not deployed; otherwise configure its approved delivery
destination. Enabled audit forwarding requires an explicit same-partition,
same-Region `audit_logs.destination_arn`; the commercial security account is
not a fallback for EUSC. Local control-plane logs remain enabled.

Verify EKS/add-on versions, AMIs, node instance availability and deployment
runner connectivity in EUSC before applying. Service principals and OIDC
audiences are not API hostnames and must not be rewritten from `.com` to `.eu`.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.57.1 |
| <a name="requirement_cloudflare"></a> [cloudflare](#requirement\_cloudflare) | >= 5.8 |
| <a name="requirement_datadog"></a> [datadog](#requirement\_datadog) | >= 3.0 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | >= 2.0 |
| <a name="requirement_random"></a> [random](#requirement\_random) | >= 3.3 |
| <a name="requirement_tls"></a> [tls](#requirement\_tls) | >= 4.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.57.1 |
| <a name="provider_cloudflare"></a> [cloudflare](#provider\_cloudflare) | >= 5.8 |
| <a name="provider_datadog"></a> [datadog](#provider\_datadog) | >= 3.0 |
| <a name="provider_kubernetes"></a> [kubernetes](#provider\_kubernetes) | >= 2.0 |
| <a name="provider_random"></a> [random](#provider\_random) | >= 3.3 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |
| <a name="provider_tls"></a> [tls](#provider\_tls) | >= 4.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_datadog_monitoring"></a> [datadog\_monitoring](#module\_datadog\_monitoring) | git::https://github.com/worldcoin/terraform-datadog-kubernetes | v1.5.2 |
| <a name="module_datadog_monitoring_for_user"></a> [datadog\_monitoring\_for\_user](#module\_datadog\_monitoring\_for\_user) | git::https://github.com/worldcoin/terraform-datadog-kubernetes | v1.5.2 |
| <a name="module_gateway_api_external_alb"></a> [gateway\_api\_external\_alb](#module\_gateway\_api\_external\_alb) | git::https://github.com/worldcoin/terraform-aws-alb.git | v3.0.0 |
| <a name="module_gateway_api_external_nlb"></a> [gateway\_api\_external\_nlb](#module\_gateway\_api\_external\_nlb) | git::https://github.com/worldcoin/terraform-aws-nlb.git | v2.0.0 |
| <a name="module_gateway_api_internal_alb"></a> [gateway\_api\_internal\_alb](#module\_gateway\_api\_internal\_alb) | git::https://github.com/worldcoin/terraform-aws-alb.git | v2.0.3 |
| <a name="module_gateway_api_internal_nlb"></a> [gateway\_api\_internal\_nlb](#module\_gateway\_api\_internal\_nlb) | git::https://github.com/worldcoin/terraform-aws-nlb.git | v2.0.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_autoscaling_group.enclave_track](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_group) | resource |
| [aws_autoscaling_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_group) | resource |
| [aws_cloudwatch_event_rule.spot_aws_ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_rule.spot_aws_health](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_rule) | resource |
| [aws_cloudwatch_event_target.spot_aws_ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_event_target.spot_aws_health](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_event_target) | resource |
| [aws_cloudwatch_log_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group) | resource |
| [aws_cloudwatch_log_subscription_filter.security_audit](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_subscription_filter) | resource |
| [aws_efs_file_system.persistent_volume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_file_system) | resource |
| [aws_efs_file_system_policy.persistent_volume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_file_system_policy) | resource |
| [aws_efs_mount_target.persistent_volume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/efs_mount_target) | resource |
| [aws_eks_access_entry.aws_devops_agent](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_entry) | resource |
| [aws_eks_access_entry.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_entry) | resource |
| [aws_eks_access_policy_association.aws_devops_agent](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_policy_association) | resource |
| [aws_eks_access_policy_association.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_access_policy_association) | resource |
| [aws_eks_addon.coredns](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.ebs_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.eks_node_monitoring_agent](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.eks_pod_identity_agent](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.kube_proxy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.metrics_server](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.mountpoint_s3_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.snapshot_controller](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_addon.vpc_cni](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_addon) | resource |
| [aws_eks_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_cluster) | resource |
| [aws_eks_node_group.al2023](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_node_group) | resource |
| [aws_eks_pod_identity_association.argocd_image_updater](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.cni_metrics_helper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.ebs_csi_controller](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.ecr_credentials_sync](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.keda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_eks_pod_identity_association.vector](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_iam_instance_profile.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_instance_profile) | resource |
| [aws_iam_openid_connect_provider.oidc_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_openid_connect_provider) | resource |
| [aws_iam_policy.aws_load_balancer_controller_explicit_deny](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy) | resource |
| [aws_iam_role.argocd_image_updater](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.aws_efs_csi_driver](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.aws_lbc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.aws_s3_mountpoint_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.cni_metrics_helper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.ebs_csi_controller](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.ecr_credentials_sync](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.karpenter](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.keda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.kube_ops](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.security_audit](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role.vector](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.aws_efs_csi_driver](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.aws_lbc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.aws_s3_mountpoint_csi](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.cni_metrics_helper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.dockerhub_pull_through_cache](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.karpenter](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.keda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.kube_ops](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.node_inline_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.security_audit](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy.vector](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_iam_role_policy_attachment.argocd_image_updater](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.aws_load_balancer_controller_explicit_deny](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.ebs_csi_controller](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.ecr_credentials_sync](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_kms_key.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_key) | resource |
| [aws_launch_template.al2023](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template) | resource |
| [aws_launch_template.enclave_track](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template) | resource |
| [aws_launch_template.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template) | resource |
| [aws_secretsmanager_secret.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret) | resource |
| [aws_secretsmanager_secret_version.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_version) | resource |
| [aws_security_group.cluster](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_security_group.node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_security_group.persistent_volume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_security_group_rule.additional_cluster_security_group_rules](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.additional_rule](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.cluster_egress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.cluster_from_node_ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.gateway_api_external_alb_to_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.gateway_api_external_nlb_to_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.gateway_api_internal_alb_to_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.gateway_api_internal_nlb_to_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.node_allow_vpc_dns_tcp](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.node_allow_vpc_dns_udp](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.node_egress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.node_from_cluster_ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.node_to_node_ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.persistent_volume_from_node_ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.tfe_and_gha_cluster_ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_sqs_queue.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sqs_queue) | resource |
| [aws_sqs_queue_policy.spot_notifications_sqs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/sqs_queue_policy) | resource |
| [cloudflare_dns_record.monitoring](https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs/resources/dns_record) | resource |
| [datadog_monitor.oom](https://registry.terraform.io/providers/DataDog/datadog/latest/docs/resources/monitor) | resource |
| [datadog_monitor.oom_for_user](https://registry.terraform.io/providers/DataDog/datadog/latest/docs/resources/monitor) | resource |
| [datadog_synthetics_test.cluster_monitoring](https://registry.terraform.io/providers/DataDog/datadog/latest/docs/resources/synthetics_test) | resource |
| [kubernetes_cluster_role_binding_v1.namespace_creators](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/cluster_role_binding_v1) | resource |
| [kubernetes_cluster_role_binding_v1.tfh_cluster_admins](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/cluster_role_binding_v1) | resource |
| [kubernetes_config_map_v1.this](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/config_map_v1) | resource |
| [kubernetes_config_map_v1_data.aws_auth](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/config_map_v1_data) | resource |
| [kubernetes_manifest.gateway_api_crds](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gateway_class_alb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gateway_class_nlb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_ext_alb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_ext_alb_config](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_ext_nlb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_ext_nlb_config](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_int_alb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_int_alb_config](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_int_nlb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_manifest.gw_int_nlb_config](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest) | resource |
| [kubernetes_secret_v1.datadog](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/secret_v1) | resource |
| [kubernetes_storage_class_v1.efs](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/storage_class_v1) | resource |
| [kubernetes_storage_class_v1.gp3](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/storage_class_v1) | resource |
| [random_password.dd_clusteragent_token](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/password) | resource |
| [terraform_data.gateway_api_lb_name_validation](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.account](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_eks_cluster.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_cluster) | data source |
| [aws_eks_cluster_auth.default](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_cluster_auth) | data source |
| [aws_eks_cluster_auth.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_cluster_auth) | data source |
| [aws_eks_clusters.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/eks_clusters) | data source |
| [aws_iam_policy_document.argocd_image_updater_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_efs_csi_driver](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_efs_csi_driver_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_load_balancer](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_load_balancer_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_load_balancer_controller_explicit_deny](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_s3_mountpoint_csi_s3_access](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.aws_s3_mountpoint_csi_s3_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.cluster_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.cni_metrics_helper](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.cni_metrics_helper_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.cw_logs_firehose_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.dockerhub_pull_through_cache](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.ecr_credentials_sync_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.eks_pod_identity_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.karpenter](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.karpenter_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.keda](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.keda_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.kms](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.kube_ops](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.node_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.security_audit](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.security_audit_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.spot_notification_sqs_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.vector](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.vector_assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_roles.aws_load_balancer_controller](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_roles) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_ssm_parameter.al2023_ami](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |
| [aws_vpc.cluster_vpc](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/vpc) | data source |
| [cloudflare_ip_ranges.cloudflare](https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs/data-sources/ip_ranges) | data source |
| [cloudflare_zone.worldcoin_dev](https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs/data-sources/zone) | data source |
| [datadog_synthetics_locations.locations](https://registry.terraform.io/providers/DataDog/datadog/latest/docs/data-sources/synthetics_locations) | data source |
| [kubernetes_resources.gateway_api_crds_check](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/data-sources/resources) | data source |
| [tls_certificate.this](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/data-sources/certificate) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_access_entries"></a> [access\_entries](#input\_access\_entries) | Map of access entries to add to the cluster | <pre>map(object({<br/>    principal_arn           = string<br/>    kubernetes_groups       = optional(list(string), null)<br/>    type                    = optional(string, "STANDARD")<br/>    tags                    = optional(map(string), {})<br/>    access_scope_type       = optional(string, "namespace")<br/>    access_scope_namespaces = optional(list(string), [])<br/>    policy_arn              = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_additional_cluster_security_group_rules"></a> [additional\_cluster\_security\_group\_rules](#input\_additional\_cluster\_security\_group\_rules) | Additional cluster security group rules | <pre>list(object({<br/>    type      = string<br/>    from_port = number<br/>    to_port   = number<br/>    protocol  = string<br/><br/>    description                = optional(string)<br/>    cidr_blocks                = optional(list(string))<br/>    ipv6_cidr_blocks           = optional(list(string))<br/>    prefix_list_ids            = optional(list(string))<br/>    self                       = optional(bool)<br/>    source_node_security_group = optional(bool, false)<br/>    sg_id                      = optional(string)<br/>  }))</pre> | `[]` | no |
| <a name="input_additional_open_ports"></a> [additional\_open\_ports](#input\_additional\_open\_ports) | Additional ports accessible from the Internet for the ALB | <pre>set(object({<br/>    port     = number<br/>    protocol = optional(string, "tcp")<br/>  }))</pre> | `[]` | no |
| <a name="input_additional_security_group_rules"></a> [additional\_security\_group\_rules](#input\_additional\_security\_group\_rules) | Additional security group rules | <pre>list(object({<br/>    type      = string<br/>    from_port = number<br/>    to_port   = number<br/>    protocol  = string<br/><br/>    description                   = optional(string)<br/>    cidr_blocks                   = optional(list(string))<br/>    ipv6_cidr_blocks              = optional(list(string))<br/>    prefix_list_ids               = optional(list(string))<br/>    self                          = optional(bool)<br/>    source_cluster_security_group = optional(bool, false)<br/>    sg_id                         = optional(string)<br/>  }))</pre> | `[]` | no |
| <a name="input_alb_idle_timeout"></a> [alb\_idle\_timeout](#input\_alb\_idle\_timeout) | The time in seconds that the connection is allowed to be idle | `number` | `60` | no |
| <a name="input_alb_logs_bucket_id"></a> [alb\_logs\_bucket\_id](#input\_alb\_logs\_bucket\_id) | The ID of the S3 bucket to store logs in for ALB. | `string` | n/a | yes |
| <a name="input_argocd_image_updater_enabled"></a> [argocd\_image\_updater\_enabled](#input\_argocd\_image\_updater\_enabled) | Whether to create a role and Pod Identity association for the argocd/argocd-image-updater Deployment so it can read ECR image tags without IMDS | `bool` | `true` | no |
| <a name="input_argocd_role_arn"></a> [argocd\_role\_arn](#input\_argocd\_role\_arn) | The ARN of the remote ArgoCD role used to assume eks-cluster role | `string` | `null` | no |
| <a name="input_audit_logs"></a> [audit\_logs](#input\_audit\_logs) | Forward EKS control plane logs to a regional CloudWatch Logs destination. Null destination\_arn selects the commercial security-prod default; other partitions require an explicit destination. | <pre>object({<br/>    enabled         = optional(bool, true)<br/>    destination_arn = optional(string)<br/>  })</pre> | `{}` | no |
| <a name="input_authentication_mode"></a> [authentication\_mode](#input\_authentication\_mode) | The authentication mode for the cluster. Valid values are `CONFIG_MAP`, `API` or `API_AND_CONFIG_MAP` | `string` | `"API_AND_CONFIG_MAP"` | no |
| <a name="input_aws_autoscaling_group_enabled"></a> [aws\_autoscaling\_group\_enabled](#input\_aws\_autoscaling\_group\_enabled) | Whether to enable AWS Autoscaling group | `bool` | `true` | no |
| <a name="input_aws_devops_agent_access_enabled"></a> [aws\_devops\_agent\_access\_enabled](#input\_aws\_devops\_agent\_access\_enabled) | Add account-local AWS DevOps Agent access when EKS API authentication is enabled. Disable if the account role is absent or its access entry is managed separately. | `bool` | `true` | no |
| <a name="input_aws_load_balancer_iam_role_enabled"></a> [aws\_load\_balancer\_iam\_role\_enabled](#input\_aws\_load\_balancer\_iam\_role\_enabled) | Whether to enable the IAM role for the AWS Load Balancer | `bool` | `true` | no |
| <a name="input_cluster_endpoint_public_access"></a> [cluster\_endpoint\_public\_access](#input\_cluster\_endpoint\_public\_access) | Indicates whether or not the Amazon EKS public API server endpoint is enabled | `bool` | `false` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | The name of the cluster. Has to be unique per region per account. | `string` | n/a | yes |
| <a name="input_cluster_version"></a> [cluster\_version](#input\_cluster\_version) | The Kubernetes version to use for the cluster. | `string` | `"1.36"` | no |
| <a name="input_config_maps"></a> [config\_maps](#input\_config\_maps) | Non-secret ConfigMaps to manage in existing namespaces, keyed by a stable Terraform identifier. Values are stored in Terraform state. | <pre>map(object({<br/>    name      = string<br/>    namespace = string<br/>    data      = map(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_coredns_max_replicas"></a> [coredns\_max\_replicas](#input\_coredns\_max\_replicas) | Maximum number of replicas for CoreDNS | `number` | `10` | no |
| <a name="input_coredns_min_replicas"></a> [coredns\_min\_replicas](#input\_coredns\_min\_replicas) | Minimum number of replicas for CoreDNS | `number` | `2` | no |
| <a name="input_datadog_api_key"></a> [datadog\_api\_key](#input\_datadog\_api\_key) | Datadog API key. Stored in kube-system namespace as a secret. | `string` | n/a | yes |
| <a name="input_deploy_desired_vs_status_critical"></a> [deploy\_desired\_vs\_status\_critical](#input\_deploy\_desired\_vs\_status\_critical) | Threshold for critical for Desired pods vs current pods (Deployments) | `number` | `10` | no |
| <a name="input_deploy_desired_vs_status_evaluation_period"></a> [deploy\_desired\_vs\_status\_evaluation\_period](#input\_deploy\_desired\_vs\_status\_evaluation\_period) | Evaluation period for Desired pods vs current pods (Deployments) | `string` | `"last_15m"` | no |
| <a name="input_deploy_desired_vs_status_warning"></a> [deploy\_desired\_vs\_status\_warning](#input\_deploy\_desired\_vs\_status\_warning) | Threshold for warning for Desired pods vs current pods (Deployments) | `number` | `1` | no |
| <a name="input_dockerhub_pull_through_cache_repositories_arn"></a> [dockerhub\_pull\_through\_cache\_repositories\_arn](#input\_dockerhub\_pull\_through\_cache\_repositories\_arn) | Repository ARN pattern for the DockerHub pull-through cache. The default targets the commercial internal-tools cache; other partitions must supply a cache in their own partition. | `string` | `"arn:aws:ecr:us-east-1:507152310572:repository/docker-cache/*"` | no |
| <a name="input_drop_invalid_header_fields"></a> [drop\_invalid\_header\_fields](#input\_drop\_invalid\_header\_fields) | Drop invalid header fields | `bool` | `true` | no |
| <a name="input_ebs_csi_metadata_sources"></a> [ebs\_csi\_metadata\_sources](#input\_ebs\_csi\_metadata\_sources) | Comma-separated metadata sources for the aws-ebs-csi-driver node plugin, rendered as node.metadataSources. Defaults to kubernetes because every cluster runs at IMDS hop limit 1, where the driver's own default order (imds then kubernetes) always fails the imds attempt first and costs a 5s timeout plus one error log per node start (INFRA-7097). Set to null to send no configuration and let the driver use its own default, which is only meaningful on a cluster at hop limit 2 or higher. Valid tokens: imds, kubernetes, metadata-labeler. | `string` | `"kubernetes"` | no |
| <a name="input_ecr_credentials_sync_enabled"></a> [ecr\_credentials\_sync\_enabled](#input\_ecr\_credentials\_sync\_enabled) | Whether to create a role and Pod Identity association for the argocd/ecr-credentials-sync CronJob so it can call ecr:GetAuthorizationToken without IMDS | `bool` | `true` | no |
| <a name="input_efs_csi_driver_enabled"></a> [efs\_csi\_driver\_enabled](#input\_efs\_csi\_driver\_enabled) | Whether to enable the EFS CSI driver (IAM Role & StorageClass). | `bool` | `false` | no |
| <a name="input_efs_provisioned_throughput_in_mibps"></a> [efs\_provisioned\_throughput\_in\_mibps](#input\_efs\_provisioned\_throughput\_in\_mibps) | Provisioned EFS throughput in MiB/s; required only in provisioned mode. | `number` | `null` | no |
| <a name="input_efs_throughput_mode"></a> [efs\_throughput\_mode](#input\_efs\_throughput\_mode) | Throughput mode for the EKS EFS filesystem. | `string` | `"bursting"` | no |
| <a name="input_eks_node_group"></a> [eks\_node\_group](#input\_eks\_node\_group) | Configuration for EKS node group | <pre>object({<br/>    arch         = string<br/>    types        = list(string)<br/>    disk         = optional(number, 100)<br/>    dns          = optional(string, "172.20.0.10")<br/>    min_size     = optional(number, 1)<br/>    desired_size = optional(number, 2)<br/>    max_size     = optional(number, 2)<br/>  })</pre> | `null` | no |
| <a name="input_enable_aws_load_balancer_controller_explicit_deny"></a> [enable\_aws\_load\_balancer\_controller\_explicit\_deny](#input\_enable\_aws\_load\_balancer\_controller\_explicit\_deny) | Safety switch: set to false to disable creating the aws-load-balancer-controller explicit deny policy and attachment. | `bool` | `true` | no |
| <a name="input_enable_deletion_protection"></a> [enable\_deletion\_protection](#input\_enable\_deletion\_protection) | Whether to enable deletion protection on the Gateway API NLB/ALB load balancers. Set to false before destroying the cluster. | `bool` | `true` | no |
| <a name="input_enclave_tracks"></a> [enclave\_tracks](#input\_enclave\_tracks) | Additional enclave tracks for multi-version deployments. Key is used as track identifier. | <pre>map(object({<br/>    autoscaling_group = optional(object({<br/>      size     = optional(number, 1)<br/>      min_size = optional(number, 0)<br/>      max_size = optional(number, 10)<br/>    }), {})<br/>    instance_type  = optional(string)<br/>    cpu_allocation = optional(string)<br/>    # Cluster Autoscaler's advertised hugepage capacity in MiB. Null preserves<br/>    # the legacy behavior of deriving it from memory_allocation.<br/>    hugepages         = optional(string)<br/>    memory_allocation = optional(string)<br/>    arch              = optional(string, "amd64")<br/>  }))</pre> | `{}` | no |
| <a name="input_enclaves_cpu_allocation"></a> [enclaves\_cpu\_allocation](#input\_enclaves\_cpu\_allocation) | Number of CPUs to allocate for Nitro Enclaves per node | `string` | `"4"` | no |
| <a name="input_enclaves_instance_type"></a> [enclaves\_instance\_type](#input\_enclaves\_instance\_type) | Instance type for Nitro Enclaves | `string` | `"m7a.2xlarge"` | no |
| <a name="input_enclaves_memory_allocation"></a> [enclaves\_memory\_allocation](#input\_enclaves\_memory\_allocation) | Memory in MiB to allocate for Nitro Enclaves per node | `string` | `"4096"` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | Environment of cluster | `string` | n/a | yes |
| <a name="input_external_alb_hsts_header_value"></a> [external\_alb\_hsts\_header\_value](#input\_external\_alb\_hsts\_header\_value) | HSTS header for external Gateway ALBs. Use an empty string to disable ALB insertion or max-age=0 to clear returning clients' cached HSTS. Full listener overrides take precedence. | `string` | `"max-age=31536000"` | no |
| <a name="input_external_cert_arn"></a> [external\_cert\_arn](#input\_external\_cert\_arn) | ACM certificate ARN for external load balancers. | `string` | `null` | no |
| <a name="input_external_check_locations"></a> [external\_check\_locations](#input\_external\_check\_locations) | List of DD locations to check cluster availability from | `list(string)` | <pre>[<br/>  "azure:eastus",<br/>  "aws:eu-central-1",<br/>  "gcp:asia-northeast1"<br/>]</pre> | no |
| <a name="input_external_tls_listener_version"></a> [external\_tls\_listener\_version](#input\_external\_tls\_listener\_version) | Minimum TLS version for external Gateway ALB and NLB listeners. | `string` | `"1.3"` | no |
| <a name="input_extra_role_mapping"></a> [extra\_role\_mapping](#input\_extra\_role\_mapping) | Extra role mappings to add to the aws-auth configmap. | <pre>list(object({<br/>    rolearn  = string<br/>    username = string<br/>    groups   = list(string)<br/>  }))</pre> | `[]` | no |
| <a name="input_gateway_api_crds_enabled"></a> [gateway\_api\_crds\_enabled](#input\_gateway\_api\_crds\_enabled) | Install Gateway API and AWS LBC CRDs. Must be enabled before gateway\_api\_external\_enabled or gateway\_api\_internal\_enabled. | `bool` | `false` | no |
| <a name="input_gateway_api_ext_alb_extra_certificates"></a> [gateway\_api\_ext\_alb\_extra\_certificates](#input\_gateway\_api\_ext\_alb\_extra\_certificates) | Additional ACM certificate ARNs to attach as SNI certificates on the external ALB HTTPS listener, alongside the default certificate. Lets callers add SNI certs without restating listener defaults. Ignored when gateway\_api\_ext\_alb\_listener\_configs is set (that override wins). | `list(string)` | `[]` | no |
| <a name="input_gateway_api_ext_alb_listener_configs"></a> [gateway\_api\_ext\_alb\_listener\_configs](#input\_gateway\_api\_ext\_alb\_listener\_configs) | Override LoadBalancerConfiguration listenerConfigurations for the external ALB. When null, defaults to HTTPS:443 with external cert and SSL policy. | `any` | `null` | no |
| <a name="input_gateway_api_ext_alb_listeners"></a> [gateway\_api\_ext\_alb\_listeners](#input\_gateway\_api\_ext\_alb\_listeners) | Gateway listeners for the external ALB (gw-ext-alb). | `any` | <pre>[<br/>  {<br/>    "allowedRoutes": {<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "https",<br/>    "port": 443,<br/>    "protocol": "HTTPS",<br/>    "tls": {<br/>      "certificateRefs": [<br/>        {<br/>          "group": "",<br/>          "kind": "Secret",<br/>          "name": "default-cert"<br/>        }<br/>      ],<br/>      "mode": "Terminate"<br/>    }<br/>  }<br/>]</pre> | no |
| <a name="input_gateway_api_ext_nlb_listener_configs"></a> [gateway\_api\_ext\_nlb\_listener\_configs](#input\_gateway\_api\_ext\_nlb\_listener\_configs) | Override LoadBalancerConfiguration listenerConfigurations for the external NLB. When null, defaults to TLS:443 with external cert and SSL policy. | `any` | `null` | no |
| <a name="input_gateway_api_ext_nlb_listeners"></a> [gateway\_api\_ext\_nlb\_listeners](#input\_gateway\_api\_ext\_nlb\_listeners) | Gateway listeners for the external NLB (gw-ext-nlb). | `any` | <pre>[<br/>  {<br/>    "allowedRoutes": {<br/>      "kinds": [<br/>        {<br/>          "group": "gateway.networking.k8s.io",<br/>          "kind": "TCPRoute"<br/>        }<br/>      ],<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "tcp",<br/>    "port": 80,<br/>    "protocol": "TCP"<br/>  },<br/>  {<br/>    "allowedRoutes": {<br/>      "kinds": [<br/>        {<br/>          "group": "gateway.networking.k8s.io",<br/>          "kind": "TLSRoute"<br/>        }<br/>      ],<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "tls",<br/>    "port": 443,<br/>    "protocol": "TLS",<br/>    "tls": {<br/>      "certificateRefs": [<br/>        {<br/>          "group": "",<br/>          "kind": "Secret",<br/>          "name": "default-cert"<br/>        }<br/>      ],<br/>      "mode": "Terminate"<br/>    }<br/>  }<br/>]</pre> | no |
| <a name="input_gateway_api_external_alb_egress_sg_rules"></a> [gateway\_api\_external\_alb\_egress\_sg\_rules](#input\_gateway\_api\_external\_alb\_egress\_sg\_rules) | Replacement outbound rules for the external Gateway API ALB's internet SG. Null inherits empty internet-SG egress and forwarding through the backend SG's VPC ranges. Configure destinations outside those ranges explicitly. | <pre>set(object({<br/>    description      = optional(string, "")<br/>    protocol         = string<br/>    from_port        = number<br/>    to_port          = number<br/>    security_groups  = optional(list(string), [])<br/>    cidr_blocks      = optional(list(string), [])<br/>    ipv6_cidr_blocks = optional(list(string), [])<br/>  }))</pre> | `null` | no |
| <a name="input_gateway_api_external_alb_sg_rules"></a> [gateway\_api\_external\_alb\_sg\_rules](#input\_gateway\_api\_external\_alb\_sg\_rules) | Additional ingress rules for the external Gateway API ALB's backend security group (terraform-aws-alb's backend\_ingress\_rules — the frontend SG is managed separately via Cloudflare IPs/open\_to\_all), appended to the module's own defaults — this does not replace them. | <pre>list(object({<br/>    description      = optional(string, "")<br/>    protocol         = optional(string, "tcp")<br/>    port             = number<br/>    cidr_blocks      = optional(list(string))<br/>    ipv6_cidr_blocks = optional(list(string))<br/>    security_groups  = optional(list(string))<br/>  }))</pre> | `[]` | no |
| <a name="input_gateway_api_external_enabled"></a> [gateway\_api\_external\_enabled](#input\_gateway\_api\_external\_enabled) | Create internet-facing ALB and NLB for Gateway API (external, external-nonhttp). Requires gateway\_api\_crds\_enabled = true. | `bool` | `false` | no |
| <a name="input_gateway_api_external_nlb_egress_sg_rules"></a> [gateway\_api\_external\_nlb\_egress\_sg\_rules](#input\_gateway\_api\_external\_nlb\_egress\_sg\_rules) | Replacement outbound rules for the external Gateway API NLB. Null allows TCP 5052, 5053, 8080, 8081, 8085 and 8443 to associated VPC IPv4 CIDRs; [] removes outbound rules. Include other target/health-check ports, IPv6 or cross-VPC destinations in explicit overrides. | <pre>set(object({<br/>    description      = optional(string, "")<br/>    protocol         = string<br/>    from_port        = number<br/>    to_port          = number<br/>    security_groups  = optional(list(string), [])<br/>    cidr_blocks      = optional(list(string), [])<br/>    ipv6_cidr_blocks = optional(list(string), [])<br/>  }))</pre> | `null` | no |
| <a name="input_gateway_api_external_nlb_sg_rules"></a> [gateway\_api\_external\_nlb\_sg\_rules](#input\_gateway\_api\_external\_nlb\_sg\_rules) | Additional LB security group ingress rules for the external Gateway API NLB, appended to the module's own defaults (ports 80/443 from Cloudflare IPs) — this does not replace them. | <pre>list(object({<br/>    description      = optional(string, "")<br/>    protocol         = optional(string, "tcp")<br/>    port             = number<br/>    cidr_blocks      = optional(list(string))<br/>    ipv6_cidr_blocks = optional(list(string))<br/>    security_groups  = optional(list(string))<br/>  }))</pre> | `[]` | no |
| <a name="input_gateway_api_int_alb_extra_certificates"></a> [gateway\_api\_int\_alb\_extra\_certificates](#input\_gateway\_api\_int\_alb\_extra\_certificates) | Additional ACM certificate ARNs to attach as SNI certificates on the internal ALB HTTPS listener, alongside the default certificate. Lets callers add SNI certs without restating listener defaults. Ignored when gateway\_api\_int\_alb\_listener\_configs is set (that override wins). | `list(string)` | `[]` | no |
| <a name="input_gateway_api_int_alb_listener_configs"></a> [gateway\_api\_int\_alb\_listener\_configs](#input\_gateway\_api\_int\_alb\_listener\_configs) | Override LoadBalancerConfiguration listenerConfigurations for the internal ALB. When null, defaults to HTTPS:443 with internal cert and SSL policy. | `any` | `null` | no |
| <a name="input_gateway_api_int_alb_listeners"></a> [gateway\_api\_int\_alb\_listeners](#input\_gateway\_api\_int\_alb\_listeners) | Gateway listeners for the internal ALB (gw-int-alb). | `any` | <pre>[<br/>  {<br/>    "allowedRoutes": {<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "https",<br/>    "port": 443,<br/>    "protocol": "HTTPS",<br/>    "tls": {<br/>      "certificateRefs": [<br/>        {<br/>          "group": "",<br/>          "kind": "Secret",<br/>          "name": "default-cert"<br/>        }<br/>      ],<br/>      "mode": "Terminate"<br/>    }<br/>  }<br/>]</pre> | no |
| <a name="input_gateway_api_int_nlb_listener_configs"></a> [gateway\_api\_int\_nlb\_listener\_configs](#input\_gateway\_api\_int\_nlb\_listener\_configs) | Override LoadBalancerConfiguration listenerConfigurations for the internal NLB. When null, defaults to TLS:443 with internal cert and SSL policy. | `any` | `null` | no |
| <a name="input_gateway_api_int_nlb_listeners"></a> [gateway\_api\_int\_nlb\_listeners](#input\_gateway\_api\_int\_nlb\_listeners) | Gateway listeners for the internal NLB (gw-int-nlb). | `any` | <pre>[<br/>  {<br/>    "allowedRoutes": {<br/>      "kinds": [<br/>        {<br/>          "group": "gateway.networking.k8s.io",<br/>          "kind": "TCPRoute"<br/>        }<br/>      ],<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "tcp",<br/>    "port": 80,<br/>    "protocol": "TCP"<br/>  },<br/>  {<br/>    "allowedRoutes": {<br/>      "kinds": [<br/>        {<br/>          "group": "gateway.networking.k8s.io",<br/>          "kind": "TLSRoute"<br/>        }<br/>      ],<br/>      "namespaces": {<br/>        "from": "All"<br/>      }<br/>    },<br/>    "name": "tls",<br/>    "port": 443,<br/>    "protocol": "TLS",<br/>    "tls": {<br/>      "certificateRefs": [<br/>        {<br/>          "group": "",<br/>          "kind": "Secret",<br/>          "name": "default-cert"<br/>        }<br/>      ],<br/>      "mode": "Terminate"<br/>    }<br/>  }<br/>]</pre> | no |
| <a name="input_gateway_api_internal_alb_default_ipv4_ingress_enabled"></a> [gateway\_api\_internal\_alb\_default\_ipv4\_ingress\_enabled](#input\_gateway\_api\_internal\_alb\_default\_ipv4\_ingress\_enabled) | Allow HTTPS from 10.0.0.0/8 to the internal Gateway API ALB. Set false with explicit gateway\_api\_internal\_alb\_sg\_rules to restrict IPv4 clients. VPC IPv6 defaults are preserved. | `bool` | `true` | no |
| <a name="input_gateway_api_internal_alb_sg_rules"></a> [gateway\_api\_internal\_alb\_sg\_rules](#input\_gateway\_api\_internal\_alb\_sg\_rules) | Ingress rules appended to the internal Gateway API ALB defaults. Set gateway\_api\_internal\_alb\_default\_ipv4\_ingress\_enabled = false to remove the default 10.0.0.0/8 rule. VPC IPv6 defaults are preserved. | <pre>list(object({<br/>    description      = optional(string, "")<br/>    protocol         = optional(string, "tcp")<br/>    port             = number<br/>    cidr_blocks      = optional(list(string))<br/>    ipv6_cidr_blocks = optional(list(string))<br/>    security_groups  = optional(list(string))<br/>  }))</pre> | `[]` | no |
| <a name="input_gateway_api_internal_enabled"></a> [gateway\_api\_internal\_enabled](#input\_gateway\_api\_internal\_enabled) | Create internal ALB and NLB for Gateway API (internal, internal-nonhttp). Requires gateway\_api\_crds\_enabled = true. | `bool` | `false` | no |
| <a name="input_gateway_api_internal_nlb_default_ipv4_ingress_enabled"></a> [gateway\_api\_internal\_nlb\_default\_ipv4\_ingress\_enabled](#input\_gateway\_api\_internal\_nlb\_default\_ipv4\_ingress\_enabled) | Allow HTTP/HTTPS from 10.0.0.0/8 to the internal Gateway API NLB. Set false with explicit gateway\_api\_internal\_nlb\_sg\_rules to restrict IPv4 clients. VPC IPv6 defaults are preserved. | `bool` | `true` | no |
| <a name="input_gateway_api_internal_nlb_egress_sg_rules"></a> [gateway\_api\_internal\_nlb\_egress\_sg\_rules](#input\_gateway\_api\_internal\_nlb\_egress\_sg\_rules) | Replacement outbound rules for the internal Gateway API NLB. Null allows TCP 5052, 5053, 8080, 8081, 8085 and 8443 to associated VPC IPv4 CIDRs; [] removes outbound rules. Include other target/health-check ports, IPv6 or cross-VPC destinations in explicit overrides. | <pre>set(object({<br/>    description      = optional(string, "")<br/>    protocol         = string<br/>    from_port        = number<br/>    to_port          = number<br/>    security_groups  = optional(list(string), [])<br/>    cidr_blocks      = optional(list(string), [])<br/>    ipv6_cidr_blocks = optional(list(string), [])<br/>  }))</pre> | `null` | no |
| <a name="input_gateway_api_internal_nlb_sg_rules"></a> [gateway\_api\_internal\_nlb\_sg\_rules](#input\_gateway\_api\_internal\_nlb\_sg\_rules) | Ingress rules appended to the internal Gateway API NLB defaults. Set gateway\_api\_internal\_nlb\_default\_ipv4\_ingress\_enabled = false to remove the default 10.0.0.0/8 rules. VPC IPv6 defaults are preserved. | <pre>list(object({<br/>    description      = optional(string, "")<br/>    protocol         = optional(string, "tcp")<br/>    port             = number<br/>    cidr_blocks      = optional(list(string))<br/>    ipv6_cidr_blocks = optional(list(string))<br/>    security_groups  = optional(list(string))<br/>  }))</pre> | `[]` | no |
| <a name="input_gateway_api_lb_name_prefix"></a> [gateway\_api\_lb\_name\_prefix](#input\_gateway\_api\_lb\_name\_prefix) | Prefix for Gateway API load balancer names. Defaults to cluster\_name. Override when cluster\_name is too long to fit within the 32-char AWS LB name limit (prefix + suffix like '-gw-ext-alb' must be <= 32). | `string` | `null` | no |
| <a name="input_gha_cidr_eu_central_1"></a> [gha\_cidr\_eu\_central\_1](#input\_gha\_cidr\_eu\_central\_1) | GitHub Actions CIDR block for eu-central-1 | `string` | `"10.52.0.0/20"` | no |
| <a name="input_gha_cidr_us_east_1"></a> [gha\_cidr\_us\_east\_1](#input\_gha\_cidr\_us\_east\_1) | GitHub Actions CIDR block for us-east-1 | `string` | `"10.0.96.0/20"` | no |
| <a name="input_github_deploy_cluster_admin_enabled"></a> [github\_deploy\_cluster\_admin\_enabled](#input\_github\_deploy\_cluster\_admin\_enabled) | Include the default github-deploy cluster-admin mapping in aws-auth. Disable only after migrating platform callers and configuring application access; additional mappings and EKS access policies remain additive. | `bool` | `true` | no |
| <a name="input_http_put_response_hop_limit"></a> [http\_put\_response\_hop\_limit](#input\_http\_put\_response\_hop\_limit) | IP TTL applied to IMDSv2 token responses, set as metadata\_options.http\_put\_response\_hop\_limit on every node launch template. Must be between 1 and 64. At 1 the response stays in the host network namespace, so a Pod one hop away cannot reach 169.254.169.254 and assume the node IAM role. Pods with hostNetwork: true share that namespace and are unaffected. | `number` | `1` | no |
| <a name="input_internal_cert_arn"></a> [internal\_cert\_arn](#input\_internal\_cert\_arn) | ACM certificate ARN for internal load balancers (falls back to external\_cert\_arn). If empty, internal\_nlb\_acm\_arn is used for backwards compatibility. | `string` | `""` | no |
| <a name="input_internal_nlb_acm_arn"></a> [internal\_nlb\_acm\_arn](#input\_internal\_nlb\_acm\_arn) | (Deprecated: use internal\_cert\_arn) The ARN of the certificate to use for internal NLB. | `string` | `""` | no |
| <a name="input_internal_tls_listener_version"></a> [internal\_tls\_listener\_version](#input\_internal\_tls\_listener\_version) | Minimum TLS version for internal Gateway ALB and NLB listeners. | `string` | `"1.3"` | no |
| <a name="input_kube_ops_enabled"></a> [kube\_ops\_enabled](#input\_kube\_ops\_enabled) | Whether to create a role and association for kube-ops | `bool` | `true` | no |
| <a name="input_kubelet_extra_args"></a> [kubelet\_extra\_args](#input\_kubelet\_extra\_args) | kubelet extra args to pass to the node group | `string` | `"--register-with-taints=critical:NoExecute"` | no |
| <a name="input_kubernetes_provider_enabled"></a> [kubernetes\_provider\_enabled](#input\_kubernetes\_provider\_enabled) | Create Kubernetes resources. Set to false for initial cluster creation and before cluster removal. | `bool` | `true` | no |
| <a name="input_memory_limits_low_perc_enabled"></a> [memory\_limits\_low\_perc\_enabled](#input\_memory\_limits\_low\_perc\_enabled) | Enable memory limits low percentage alert | `bool` | `false` | no |
| <a name="input_monitor_system_workload_only"></a> [monitor\_system\_workload\_only](#input\_monitor\_system\_workload\_only) | Monitor system workloads only (infra team). | `bool` | `false` | no |
| <a name="input_monitoring_enabled"></a> [monitoring\_enabled](#input\_monitoring\_enabled) | Whether to enable monitoring (Datadog). | `bool` | `true` | no |
| <a name="input_monitoring_external_enabled"></a> [monitoring\_external\_enabled](#input\_monitoring\_external\_enabled) | Whether to enable external monitoring (Datadog Synthetics). | `bool` | `true` | no |
| <a name="input_monitoring_notification_channel"></a> [monitoring\_notification\_channel](#input\_monitoring\_notification\_channel) | The Datadog notification channel to use for monitoring alerts (infra team). | `string` | `"@slack-TFH-infrastructure-alerts"` | no |
| <a name="input_monitoring_reachability_fail_locations"></a> [monitoring\_reachability\_fail\_locations](#input\_monitoring\_reachability\_fail\_locations) | Number of locations to fail to trigger the reachability test | `number` | `2` | no |
| <a name="input_monitoring_reachability_failure_duration"></a> [monitoring\_reachability\_failure\_duration](#input\_monitoring\_reachability\_failure\_duration) | Time after first error when the reachability test is triggered | `number` | `300` | no |
| <a name="input_monitoring_user_workload_excluded_namespaces"></a> [monitoring\_user\_workload\_excluded\_namespaces](#input\_monitoring\_user\_workload\_excluded\_namespaces) | Namespaces excluded from user Kubernetes workload monitors. Cluster-wide storage and the separate OOM monitor are unchanged. | `set(string)` | `[]` | no |
| <a name="input_monitoring_user_workload_notification_channel"></a> [monitoring\_user\_workload\_notification\_channel](#input\_monitoring\_user\_workload\_notification\_channel) | Monitor user workload and send alerts to team channel/webhook). | `string` | `""` | no |
| <a name="input_monitoring_user_workload_team"></a> [monitoring\_user\_workload\_team](#input\_monitoring\_user\_workload\_team) | The team tag for monitoring user workload. | `string` | `""` | no |
| <a name="input_mtls_enabled"></a> [mtls\_enabled](#input\_mtls\_enabled) | Enable mutual TLS (mTLS) on the ALB TLS listener | `bool` | `true` | no |
| <a name="input_mtls_s3_key"></a> [mtls\_s3\_key](#input\_mtls\_s3\_key) | S3 object key of the CA bundle for the external Gateway API ALB in the regional wld-mtls-ca bucket. | `string` | `"ca_cert/RootCA.pem"` | no |
| <a name="input_namespace_creator_groups"></a> [namespace\_creator\_groups](#input\_namespace\_creator\_groups) | Additional Kubernetes groups bound to the existing NamespaceCreator ClusterRole. Requires that role to grant only namespace creation. | `set(string)` | `[]` | no |
| <a name="input_nlb_az_affinity"></a> [nlb\_az\_affinity](#input\_nlb\_az\_affinity) | Per-NLB AZ-affinity overrides for the gateway-api NLBs (gateway\_api\_internal, gateway\_api\_external). Unset sub-fields preserve prior module behavior (enable\_cross\_zone\_load\_balancing = true, dns\_record\_client\_routing\_policy = "any\_availability\_zone"). | <pre>object({<br/>    gateway_api_internal = optional(object({<br/>      enable_cross_zone_load_balancing = optional(bool, true)<br/>      dns_record_client_routing_policy = optional(string, "any_availability_zone")<br/>    }), {})<br/>    gateway_api_external = optional(object({<br/>      enable_cross_zone_load_balancing = optional(bool, true)<br/>      dns_record_client_routing_policy = optional(string, "any_availability_zone")<br/>    }), {})<br/>  })</pre> | `{}` | no |
| <a name="input_node_instance_profile_inline_policies"></a> [node\_instance\_profile\_inline\_policies](#input\_node\_instance\_profile\_inline\_policies) | Inline policies to attach to the node instance profile. Key is the name of the policy, value is the policy document. | `map(string)` | `{}` | no |
| <a name="input_node_monitoring_agent_enabled"></a> [node\_monitoring\_agent\_enabled](#input\_node\_monitoring\_agent\_enabled) | Enable node monitoring agent | `bool` | `false` | no |
| <a name="input_on_demand_base_capacity"></a> [on\_demand\_base\_capacity](#input\_on\_demand\_base\_capacity) | The number of minimum on-demand instances to launch. | `number` | `1` | no |
| <a name="input_on_demand_percentage_above_base_capacity"></a> [on\_demand\_percentage\_above\_base\_capacity](#input\_on\_demand\_percentage\_above\_base\_capacity) | The percentage of on-demand instances to use above the base capacity | `number` | `50` | no |
| <a name="input_open_to_all"></a> [open\_to\_all](#input\_open\_to\_all) | Set to `true` if you want to open the cluster to all traffic from internet | `bool` | `false` | no |
| <a name="input_public_access_cidrs"></a> [public\_access\_cidrs](#input\_public\_access\_cidrs) | List of CIDR blocks. Indicates which CIDR blocks can access the Amazon EKS public API server endpoint when enabled. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_region"></a> [region](#input\_region) | AWS Region | `string` | n/a | yes |
| <a name="input_replicaset_incomplete_enabled"></a> [replicaset\_incomplete\_enabled](#input\_replicaset\_incomplete\_enabled) | Whether to enable the ReplicaSet Incomplete alert. | `bool` | `true` | no |
| <a name="input_replicaset_unavailable_enabled"></a> [replicaset\_unavailable\_enabled](#input\_replicaset\_unavailable\_enabled) | Whether to enable the ReplicaSet Unavailable alert. | `bool` | `true` | no |
| <a name="input_s3_mountpoint_csi_driver_enabled"></a> [s3\_mountpoint\_csi\_driver\_enabled](#input\_s3\_mountpoint\_csi\_driver\_enabled) | Whether to enable the S3 mountpoint CSI driver | `bool` | `false` | no |
| <a name="input_s3_mountpoint_csi_s3_bucket_arns"></a> [s3\_mountpoint\_csi\_s3\_bucket\_arns](#input\_s3\_mountpoint\_csi\_s3\_bucket\_arns) | List of S3 bucket ARNs to allow access from the S3 mountpoint CSI driver | `list(string)` | <pre>[<br/>  "*"<br/>]</pre> | no |
| <a name="input_static_autoscaling_group"></a> [static\_autoscaling\_group](#input\_static\_autoscaling\_group) | Configuration for static autoscaling group | <pre>object({<br/>    size = number<br/>    arch = optional(string, null)<br/>    type = string<br/>  })</pre> | `null` | no |
| <a name="input_storage_class"></a> [storage\_class](#input\_storage\_class) | Configuration for the storage class that defines how volumes are allocated in Kubernetes. | <pre>object({<br/>    volume_binding_mode    = optional(string, "WaitForFirstConsumer")<br/>    allow_volume_expansion = optional(bool, true)<br/>  })</pre> | <pre>{<br/>  "allow_volume_expansion": true,<br/>  "volume_binding_mode": "WaitForFirstConsumer"<br/>}</pre> | no |
| <a name="input_tfe_cidr"></a> [tfe\_cidr](#input\_tfe\_cidr) | Terraform Enterprise CIDR block | `string` | `"10.52.160.0/20"` | no |
| <a name="input_use_private_subnets"></a> [use\_private\_subnets](#input\_use\_private\_subnets) | Set to `true` to place EKS node groups in private subnets, `false` to use public subnets. | `bool` | `true` | no |
| <a name="input_use_private_subnets_for_internal_nlb"></a> [use\_private\_subnets\_for\_internal\_nlb](#input\_use\_private\_subnets\_for\_internal\_nlb) | Set to `true` if you want to use private subnets for internal NLB | `bool` | `false` | no |
| <a name="input_vector_s3_bucket_arns"></a> [vector\_s3\_bucket\_arns](#input\_vector\_s3\_bucket\_arns) | S3 bucket ARNs Vector is allowed to write logs to. Empty disables Vector IAM role and pod identity association. | `list(string)` | <pre>[<br/>  "arn:aws:s3:::wld-log-archive"<br/>]</pre> | no |
| <a name="input_vpc_cni_enable_network_policy"></a> [vpc\_cni\_enable\_network\_policy](#input\_vpc\_cni\_enable\_network\_policy) | Enable Kubernetes NetworkPolicy enforcement via the VPC CNI node agent | `bool` | `false` | no |
| <a name="input_vpc_cni_enable_pod_eni"></a> [vpc\_cni\_enable\_pod\_eni](#input\_vpc\_cni\_enable\_pod\_eni) | Enable pod ENI support | `bool` | `false` | no |
| <a name="input_vpc_cni_enable_prefix_delegation"></a> [vpc\_cni\_enable\_prefix\_delegation](#input\_vpc\_cni\_enable\_prefix\_delegation) | Enable prefix delegation for IPv6, allocate IPs in /28 blocks (instead of all at once) | `bool` | `false` | no |
| <a name="input_vpc_cni_external_snat"></a> [vpc\_cni\_external\_snat](#input\_vpc\_cni\_external\_snat) | Needed to enable cross-vpc pod-to-pod communication - see: https://github.com/aws/amazon-vpc-cni-k8s?tab=readme-ov-file#aws_vpc_k8s_cni_externalsnat | `string` | `false` | no |
| <a name="input_vpc_cni_pod_security_group_enforcing_mode"></a> [vpc\_cni\_pod\_security\_group\_enforcing\_mode](#input\_vpc\_cni\_pod\_security\_group\_enforcing\_mode) | Set pod security group enforcing mode | `string` | `"standard"` | no |
| <a name="input_vpc_cni_version_override"></a> [vpc\_cni\_version\_override](#input\_vpc\_cni\_version\_override) | The version of the VPC CNI plugin to use. If not specified, the default version for the cluster version will be used. | `string` | `""` | no |
| <a name="input_vpc_cni_warm_eni_target"></a> [vpc\_cni\_warm\_eni\_target](#input\_vpc\_cni\_warm\_eni\_target) | Number of ENIs to keep warm for each node to speed up pod scheduling | `string` | `"1"` | no |
| <a name="input_vpc_cni_warm_ip_target"></a> [vpc\_cni\_warm\_ip\_target](#input\_vpc\_cni\_warm\_ip\_target) | Number of IPs to keep warm for each node to speed up pod scheduling | `string` | `"4"` | no |
| <a name="input_vpc_config"></a> [vpc\_config](#input\_vpc\_config) | VPC configuration from aws/vps module | <pre>object({<br/>    vpc_id          = string<br/>    private_subnets = list(string)<br/>    public_subnets  = list(string)<br/>  })</pre> | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_cluster_certificate_authority_data"></a> [cluster\_certificate\_authority\_data](#output\_cluster\_certificate\_authority\_data) | Base64 encoded certificate data required to communicate with the cluster |
| <a name="output_cluster_endpoint"></a> [cluster\_endpoint](#output\_cluster\_endpoint) | Endpoint for your Kubernetes API server |
| <a name="output_cluster_oidc_issuer_url"></a> [cluster\_oidc\_issuer\_url](#output\_cluster\_oidc\_issuer\_url) | The OIDC issuer URL for the EKS cluster |
| <a name="output_gateway_api_external_alb_arn"></a> [gateway\_api\_external\_alb\_arn](#output\_gateway\_api\_external\_alb\_arn) | ARN of the external Gateway API ALB |
| <a name="output_gateway_api_external_alb_dns_name"></a> [gateway\_api\_external\_alb\_dns\_name](#output\_gateway\_api\_external\_alb\_dns\_name) | DNS name of the external Gateway API ALB |
| <a name="output_gateway_api_external_nlb_arn"></a> [gateway\_api\_external\_nlb\_arn](#output\_gateway\_api\_external\_nlb\_arn) | ARN of the external Gateway API NLB |
| <a name="output_gateway_api_external_nlb_dns_name"></a> [gateway\_api\_external\_nlb\_dns\_name](#output\_gateway\_api\_external\_nlb\_dns\_name) | DNS name of the external Gateway API NLB |
| <a name="output_gateway_api_internal_alb_arn"></a> [gateway\_api\_internal\_alb\_arn](#output\_gateway\_api\_internal\_alb\_arn) | ARN of the internal Gateway API ALB |
| <a name="output_gateway_api_internal_alb_dns_name"></a> [gateway\_api\_internal\_alb\_dns\_name](#output\_gateway\_api\_internal\_alb\_dns\_name) | DNS name of the internal Gateway API ALB |
| <a name="output_gateway_api_internal_nlb_arn"></a> [gateway\_api\_internal\_nlb\_arn](#output\_gateway\_api\_internal\_nlb\_arn) | ARN of the internal Gateway API NLB |
| <a name="output_gateway_api_internal_nlb_dns_name"></a> [gateway\_api\_internal\_nlb\_dns\_name](#output\_gateway\_api\_internal\_nlb\_dns\_name) | DNS name of the internal Gateway API NLB |
| <a name="output_managed_node_group_autoscaling_group_names"></a> [managed\_node\_group\_autoscaling\_group\_names](#output\_managed\_node\_group\_autoscaling\_group\_names) | Auto Scaling group names for the managed node group, or an empty list when disabled |
| <a name="output_name"></a> [name](#output\_name) | The name of the cluster |
| <a name="output_node_security_group_id"></a> [node\_security\_group\_id](#output\_node\_security\_group\_id) | The security group ID of the EKS nodes |
<!-- END_TF_DOCS -->
