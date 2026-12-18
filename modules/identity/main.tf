data "aws_partition" "current" {}

resource "aws_eks_pod_identity_association" "this" {
  for_each = var.pod_identity_enabled ? toset(var.service_accounts) : toset([])

  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = each.key
  role_arn        = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:role/${substr("${var.application}-${var.environment}", 0, 64)}"
}

resource "aws_eks_access_entry" "this" {
  for_each = toset(var.service_accounts)

  cluster_name  = var.cluster_name
  principal_arn = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:role/oidc/${substr("github-deploy-${var.application}", 0, 64)}"
  type          = "STANDARD"

  kubernetes_groups = var.deployment_kubernetes_groups == null ? [
    "NamespaceCreator",
    "gateway-deployers:${var.namespace}",
  ] : var.deployment_kubernetes_groups
}

resource "aws_eks_access_policy_association" "this" {
  for_each = toset(var.service_accounts)

  cluster_name  = aws_eks_access_entry.this[each.key].cluster_name
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSAdminPolicy"
  principal_arn = aws_eks_access_entry.this[each.key].principal_arn

  access_scope {
    type       = "namespace"
    namespaces = [var.namespace]
  }
}
