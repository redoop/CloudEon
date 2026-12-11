locals {
  # 内容指纹：覆盖所有影响产物的输入（脚本 + Maven 设置 + 版本 + 分支）
  script_files  = fileset(var.ci_dir, "*.sh")
  scripts_hash  = sha256(join(";", [for f in sort(local.script_files) : filesha256("${var.ci_dir}/${f}")]))
  settings_hash = filesha256("${var.ci_dir}/maven-settings.xml")
  fingerprint   = substr(sha256("${var.app_version}|${var.git_branch}|${local.scripts_hash}|${local.settings_hash}"), 0, 16)

  # force_rebuild=true 时用时间戳打破指纹，强制全链路重建
  force_token = var.force_rebuild ? timestamp() : "stable"

  # 各阶段共用环境（local-exec 会继承父进程环境，凭据走 NEXUS_USER/NEXUS_PASS 等变量）
  stage_env = {
    VERSION     = var.app_version
    GIT_BRANCH  = var.git_branch
    DEPLOY_PORT = tostring(var.deploy_port)
    DEPLOY_HOST = var.deploy_host
    JENKINS_URL = var.jenkins_url
    JENKINS_JOB = var.jenkins_job
  }
}
