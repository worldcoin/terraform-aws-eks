ephemeral "aws_eks_cluster_auth" "gateway" {
  count = var.gateway_api_helm_enabled ? 1 : 0
  name  = aws_eks_cluster.this.name
}

provider "helm" {
  kubernetes = {
    host                   = aws_eks_cluster.this.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.this.certificate_authority[0].data)
    token                  = one(ephemeral.aws_eks_cluster_auth.gateway[*].token)
  }
}

module "gateway_helm_crds" {
  source  = "aws-ia/eks-blueprints-addon/aws"
  version = "1.3.0"
  create  = var.gateway_api_helm_enabled

  name        = "gateway-api-crds"
  namespace   = "kube-system"
  chart       = "${path.module}/charts/gateway-manifests"
  create_role = false
  values      = [yamlencode({ manifests = values(local.gateway_api_crds) })]
}

module "gateway_helm_controller" {
  source  = "aws-ia/eks-blueprints-addon/aws"
  version = "1.3.0"
  create  = var.gateway_api_helm_enabled

  name          = "aws-load-balancer-controller"
  namespace     = "kube-system"
  repository    = "https://aws.github.io/eks-charts"
  chart         = "aws-load-balancer-controller"
  chart_version = "3.4.2"
  create_role   = false
  wait          = true
  timeout       = 600
  values = [yamlencode({
    clusterName       = var.cluster_name
    region            = var.region
    vpcId             = var.vpc_config.vpc_id
    keepTLSSecret     = false
    defaultTargetType = "ip"
    serviceAccount = {
      annotations = { "eks.amazonaws.com/role-arn" = one(aws_iam_role.aws_lbc[*].arn) }
    }
    tolerations = [{ key = "critical", operator = "Exists" }]
    controllerConfig = {
      featureGates = { ALBGatewayAPI = true, NLBGatewayAPI = true }
    }
  })]

  depends_on = [module.gateway_helm_crds, aws_eks_addon.coredns, aws_eks_node_group.al2023, aws_iam_role_policy.aws_lbc, aws_iam_role_policy_attachment.aws_load_balancer_controller_explicit_deny]
}

module "gateway_helm_objects" {
  source  = "aws-ia/eks-blueprints-addon/aws"
  version = "1.3.0"
  create  = var.gateway_api_helm_enabled

  name        = "gateway-api-objects"
  namespace   = "kube-system"
  chart       = "${path.module}/charts/gateway-manifests"
  create_role = false
  values = [yamlencode({
    manifests = [for obj in [
      local.manifest_gateway_class_alb,
      local.manifest_gateway_class_nlb,
      local.manifest_gw_ext_alb_config,
      local.manifest_gw_ext_alb,
      local.manifest_gw_ext_nlb_config,
      local.manifest_gw_ext_nlb,
      local.manifest_gw_int_alb_config,
      local.manifest_gw_int_alb,
      local.manifest_gw_int_nlb_config,
      local.manifest_gw_int_nlb
    ] : obj if obj != null]
  })]

  depends_on = [module.gateway_helm_controller]
}
