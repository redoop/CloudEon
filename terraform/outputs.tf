output "build_fingerprint" {
  description = "内容指纹（脚本+配置+版本+分支）"
  value       = local.fingerprint
}

output "build_engine" {
  description = "本次 S3 编译执行方式"
  value       = var.build_engine
}

output "git_commit" {
  description = "本次编译的源码提交"
  value       = trimspace(file("${var.ci_dir}/.last-commit"))
}

output "artifact" {
  description = "assembly 产物路径"
  value       = "/opt/ci-cache/cloudeon/src/cloudeon-assembly/target/cloudeon-assembly-${var.app_version}-release.tar.gz"
}

output "image" {
  description = "本机运行镜像"
  value       = "cloudeon:${var.app_version}"
}

output "registry_image" {
  description = "Nexus registry 中的镜像"
  value       = "192.168.100.103:8083/cloudeon:${var.app_version}"
}

output "service_url" {
  description = "CloudEon 服务地址"
  value       = var.deploy ? "http://${var.deploy_host}:${var.deploy_port}" : "未部署"
}

output "nexus_artifact" {
  description = "Nexus maven-releases 坐标"
  value       = var.publish_nexus ? "http://192.168.100.103:8081/repository/maven-releases/org/dromara/cloudeon-assembly/${var.app_version}/" : "未发布"
}

# ---------------- K8S 接入输出 ----------------
output "k8s_cluster_name" {
  description = "kind 集群名"
  value       = var.add_k8s_cluster ? var.kind_cluster_name : "未创建"
}

output "k8s_api_server" {
  description = "CloudEon 可访问的 K8S API 地址"
  value       = var.add_k8s_cluster ? "https://${var.deploy_host}:${var.kind_api_port}" : "未创建"
}

output "k8s_kubeconfig" {
  description = "给 CloudEon 用的 kubeconfig 路径"
  value       = var.add_k8s_cluster ? "/opt/ci-cache/cloudeon/kind/${var.kind_cluster_name}-for-cloudeon.conf" : "未创建"
}

output "k8s_worker_nodes" {
  description = "worker 节点数量"
  value       = var.add_k8s_cluster ? var.kind_worker_count : 0
}
