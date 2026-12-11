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
