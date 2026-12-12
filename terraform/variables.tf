variable "app_version" {
  type        = string
  default     = "v2.0.0-beta.2"
  description = "CloudEon 版本号（同时作为镜像 tag 与 Nexus 版本）"
}

variable "git_branch" {
  type        = string
  default     = "dev2.0"
  description = "CloudEon 源码分支"
}

variable "ci_dir" {
  type        = string
  default     = "/opt/ci-cache/cloudeon/terraform/scripts"
  description = "S1-S8 阶段脚本目录（默认指向本目录 scripts/；Jenkins 通过 /opt/ci-cache/cloudeon/ci 软链共用同一套）"
}

variable "build_engine" {
  type        = string
  default     = "local"
  description = "S3 编译执行方式：local（本机容器编译）| jenkins（触发 Jenkins 编译任务并等待）"

  validation {
    condition     = contains(["local", "jenkins"], var.build_engine)
    error_message = "build_engine 只能是 local 或 jenkins"
  }
}

variable "deploy" {
  type        = bool
  default     = true
  description = "是否执行 S5/S6 部署"
}

variable "deploy_port" {
  type        = number
  default     = 7700
  description = "宿主机暴露端口"
}

variable "deploy_host" {
  type        = string
  default     = "192.168.100.103"
  description = "部署目标机地址（用于冒烟探针）"
}

variable "publish_nexus" {
  type        = bool
  default     = true
  description = "是否执行 S8 发布到 Nexus"
}

variable "force_rebuild" {
  type        = bool
  default     = false
  description = "忽略内容指纹强制全量重跑（对应方法论 force_rebuild）"
}

variable "jenkins_url" {
  type        = string
  default     = "http://192.168.100.103:8089"
  description = "Jenkins 地址（build_engine=jenkins 时使用）"
}

variable "jenkins_job" {
  type        = string
  default     = "cloudeon-compile"
  description = "Jenkins 编译任务名（只跑 S1-S3，产物落 /opt/ci-cache/cloudeon/src）"
}

# ---------------- K8S 接入（kind 容器模拟） ----------------
variable "add_k8s_cluster" {
  type        = bool
  default     = true
  description = "是否创建 kind 模拟 K8S 集群并注册进 CloudEon"
}

variable "k8s_scripts_dir" {
  type        = string
  default     = "/opt/ci-cache/cloudeon/terraform/k8s-scripts"
  description = "K8S 阶段脚本目录（与 S1-S8 脚本分开，避免影响应用流水线指纹）"
}

variable "kind_cluster_name" {
  type        = string
  default     = "cloudeon-k8s"
  description = "kind 集群名"
}

variable "kind_k8s_image" {
  type        = string
  default     = "docker.m.daocloud.io/kindest/node:v1.29.0"
  description = "kind 节点镜像；CloudEon 的 fabric8 客户端不支持 K8S >= 1.33（/version 新增 emulationMajor）"
}

variable "kind_api_port" {
  type        = number
  default     = 16443
  description = "kind API Server 在宿主机的端口（绑定 0.0.0.0，供 CloudEon 容器访问）"
}

variable "kind_worker_count" {
  type        = number
  default     = 4
  description = "worker 节点数量（CloudEon 要求 >= 3；S-K0 只扩容不缩容）"
}

variable "kind_node_password" {
  type        = string
  default     = "Kind@CloudEon2026"
  description = "kind 节点 root 口令（CloudEon 节点绑定仅支持密码认证；仅用于容器化模拟集群，可用 -var 覆盖）"
}

variable "cloudeon_k8s_cluster_name" {
  type        = string
  default     = "cloudeon-k8s"
  description = "在 CloudEon 中显示的集群名/编码"
}

variable "cloudeon_namespace" {
  type        = string
  default     = "cloudeon"
  description = "CloudEon 使用的命名空间（会确保存在）"
}

variable "cloudeon_stack_id" {
  type        = number
  default     = 1
  description = "CloudEon 框架 ID（1 = EDP-2.0.0）"
}

variable "cloudeon_monitor_type" {
  type        = string
  default     = "NONE"
  description = "CloudEon 全局监控方案：NONE / INTERNAL_HELM_KUBE_PROMETHEUS / EXTERNAL_KUBE_PROMETHEUS（未装 kube-prometheus-stack 时用 NONE，否则监控配置任务会因缺 CRD 失败）"

  validation {
    condition     = contains(["NONE", "INTERNAL_HELM_KUBE_PROMETHEUS", "EXTERNAL_KUBE_PROMETHEUS"], var.cloudeon_monitor_type)
    error_message = "cloudeon_monitor_type 取值非法"
  }
}

variable "cloudeon_monitor_namespace" {
  type        = string
  default     = "monitoring"
  description = "kube-prometheus-stack 使用的命名空间（K1 会确保存在）"
}

variable "kps_image_registry" {
  type        = string
  default     = "registry.k8s.io"
  description = "kube-prometheus-stack 的 image.registry.proxy.k8s 取值；模板默认 k8s-gcr.libcuda.so 已不可用"
}

variable "kps_certgen_repo" {
  type        = string
  default     = "jkroepke/kube-webhook-certgen:1.11.2"
  description = "webhook certgen 镜像（上游在 ghcr.io，K5 会预拉到各 worker 并打上 kps_image_registry 路径）"
}

variable "kps_ksm_image" {
  type        = string
  default     = "registry.k8s.io/kube-state-metrics/kube-state-metrics:v2.21.0"
  description = "kube-state-metrics 镜像（chart 96.0.0 对应版本）"
}
