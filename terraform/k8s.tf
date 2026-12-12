# CloudEon 的 K8S 集群接入（kind 容器模拟 K8S → 注册 → 绑定节点）
# 与 S1–S8 应用流水线解耦：脚本放在独立目录，不参与应用侧内容指纹。

locals {
  k8s_script_files = fileset(var.k8s_scripts_dir, "*.sh")
  k8s_fingerprint = substr(sha256(join(";", [for f in sort(local.k8s_script_files) :
  filesha256("${var.k8s_scripts_dir}/${f}")])), 0, 16)

  k8s_env = {
    KIND_CLUSTER          = var.kind_cluster_name
    KIND_K8S_IMAGE        = var.kind_k8s_image
    KIND_API_PORT         = tostring(var.kind_api_port)
    KIND_WORKERS          = tostring(var.kind_worker_count)
    KIND_NODE_SSH_PASS    = var.kind_node_password
    HOST_IP               = var.deploy_host
    CLOUDEON_URL          = "http://${var.deploy_host}:${var.deploy_port}"
    CLOUDEON_CLUSTER_NAME = var.cloudeon_k8s_cluster_name
    CLOUDEON_NS           = var.cloudeon_namespace
    CLOUDEON_STACK_ID     = tostring(var.cloudeon_stack_id)
    CLOUDEON_MONITOR_NS   = var.cloudeon_monitor_namespace
  }
}

# S-K1 kind 集群（1 控制面 + N worker，API 绑定 0.0.0.0）
resource "terraform_data" "k8s_kind_cluster" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [
    local.k8s_fingerprint,
    var.kind_cluster_name,
    var.kind_k8s_image,
    tostring(var.kind_api_port),
    tostring(var.kind_worker_count),
    local.force_token,
  ]

  provisioner "local-exec" {
    command     = "${var.k8s_scripts_dir}/10-kind-cluster.sh"
    environment = local.k8s_env
  }
}

# S-K0 扩容 worker（kind 不支持热加节点，脚本负责创建容器 + kubeadm join）
resource "terraform_data" "k8s_add_worker" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [local.k8s_fingerprint, tostring(var.kind_worker_count), local.force_token]
  depends_on       = [terraform_data.k8s_kind_cluster]

  provisioner "local-exec" {
    command     = "${var.k8s_scripts_dir}/15-kind-add-worker.sh"
    environment = local.k8s_env
  }
}

# S-K2 节点 SSH + CloudEon 容器接入 kind 网络
resource "terraform_data" "k8s_node_ssh" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [local.k8s_fingerprint, tostring(var.kind_worker_count), local.force_token]
  depends_on       = [terraform_data.k8s_add_worker]

  provisioner "local-exec" {
    command     = "${var.k8s_scripts_dir}/11-kind-nodes-ssh.sh"
    environment = local.k8s_env
  }
}

# S-K3 注册进 CloudEon 并绑定 worker 节点
resource "terraform_data" "k8s_register" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [local.k8s_fingerprint, var.cloudeon_k8s_cluster_name, local.force_token]
  depends_on       = [terraform_data.k8s_node_ssh]

  provisioner "local-exec" {
    command     = "${var.k8s_scripts_dir}/12-cloudeon-register.sh"
    environment = local.k8s_env
  }
}

# S-K4 全局监控方案归一（避免缺 kube-prometheus CRD 时初始化失败）
resource "terraform_data" "k8s_monitor_config" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [local.k8s_fingerprint, var.cloudeon_monitor_type, local.force_token]
  depends_on       = [terraform_data.k8s_register]

  provisioner "local-exec" {
    command     = "${var.k8s_scripts_dir}/13-cloudeon-monitor-config.sh"
    environment = merge(local.k8s_env, { CLOUDEON_MONITOR_TYPE = var.cloudeon_monitor_type })
  }
}

# S-K5 监控前置：monitoring 命名空间 + 镜像预置 + kps 服务 registry 配置
resource "terraform_data" "k8s_monitoring_prep" {
  count = var.add_k8s_cluster ? 1 : 0

  triggers_replace = [local.k8s_fingerprint, var.kps_image_registry, local.force_token]
  depends_on       = [terraform_data.k8s_register]

  provisioner "local-exec" {
    command = "${var.k8s_scripts_dir}/14-monitoring-prep.sh"
    environment = merge(local.k8s_env, {
      CLOUDEON_MONITOR_NS = var.cloudeon_monitor_namespace
      KPS_IMAGE_REGISTRY  = var.kps_image_registry
      KPS_CERTGEN_REPO    = var.kps_certgen_repo
      KPS_KSM_IMAGE       = var.kps_ksm_image
    })
  }
}
