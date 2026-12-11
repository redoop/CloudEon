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
