# CloudEon 编译部署状态机（方法论 S1-S8）
# 每个阶段 = 一个 terraform_data 资源 + 一条阶段脚本；阶段之间只靠 id 与内容指纹耦合。
# 断言：阶段脚本内部各自硬断言并返回非 0，terraform apply 直接失败并指出阶段。

# ---------------- S1 取源码 ----------------
resource "terraform_data" "s1_source" {
  triggers_replace = [local.fingerprint, local.force_token]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/01-sync-source.sh"
    environment = local.stage_env
  }
}

# ---------------- S2 配置归一（幂等） ----------------
resource "terraform_data" "s2_patch" {
  triggers_replace = [terraform_data.s1_source.id, local.fingerprint, local.force_token]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/02-patch-config.sh"
    environment = local.stage_env
  }
}

# ---------------- S3 编译（Jenkins 或本地容器） ----------------
resource "terraform_data" "s3_build" {
  triggers_replace = [terraform_data.s2_patch.id, local.fingerprint, local.force_token]

  provisioner "local-exec" {
    command     = var.build_engine == "jenkins" ? "${var.ci_dir}/03-build-jenkins.sh" : "${var.ci_dir}/03-build.sh"
    environment = local.stage_env
  }
}

# ---------------- S4 打包镜像 + 归档 Nexus registry ----------------
resource "terraform_data" "s4_image" {
  triggers_replace = [terraform_data.s3_build.id, local.fingerprint, local.force_token]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/04-image.sh"
    environment = local.stage_env
  }
}

# ---------------- S5/S6 部署（数据初始化 + 起栈 + 探活） ----------------
resource "terraform_data" "s5_deploy" {
  count = var.deploy ? 1 : 0

  triggers_replace = [terraform_data.s4_image.id, tostring(var.deploy_port), local.force_token]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/05-deploy.sh"
    environment = local.stage_env
  }
}

# ---------------- S7 冒烟验证（链路探针，失败即 apply 失败） ----------------
resource "terraform_data" "s6_verify" {
  count = var.deploy ? 1 : 0

  triggers_replace = [for d in terraform_data.s5_deploy : d.id]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/06-verify.sh"
    environment = local.stage_env
  }
}

# ---------------- S8 发布 Nexus（maven-releases + raw 清单） ----------------
resource "terraform_data" "s7_publish" {
  count = var.publish_nexus ? 1 : 0

  triggers_replace = [terraform_data.s4_image.id, var.app_version, local.force_token]

  provisioner "local-exec" {
    command     = "${var.ci_dir}/07-publish-nexus.sh"
    environment = local.stage_env
  }
}
