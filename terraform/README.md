# CloudEon Terraform（编译 → 部署 一条命令）

把「取源码 / 配置归一 / 编译 / 打包镜像 / 部署 / 冒烟 / 发布 Nexus」收敛成声明式状态机。
每个阶段是一个 `terraform_data` 资源 + 一条幂等脚本；阶段失败即 `apply` 失败，并指明是哪一步。

## 目录

```
terraform/
├── versions.tf            # 仅用内建 terraform_data，无需外部 provider
├── variables.tf           # 版本、分支、端口、编译引擎、开关
├── locals.tf              # 内容指纹（脚本 + 配置 + 版本 + 分支）
├── main.tf                # S1–S8 阶段资源（DAG）
├── outputs.tf             # 产物、镜像、服务地址、Nexus 坐标
├── terraform.tfvars.example
├── scripts/               # S1–S8 阶段脚本（与 Jenkins 共用同一套）
│   ├── 00-env.sh
│   ├── 01-sync-source.sh  # S1 取源码
│   ├── 02-patch-config.sh # S2 配置归一（幂等）
│   ├── 03-build.sh        # S3 编译（本机容器引擎）
│   ├── 03-build-jenkins.sh# S3 编译（Jenkins 引擎）
│   ├── 04-image.sh        # S4 镜像 + 归档 Nexus registry
│   ├── 05-deploy.sh       # S5/S6 部署 + 探活
│   ├── 06-verify.sh       # S7 冒烟（链路探针）
│   ├── 07-publish-nexus.sh# S8 发布（maven-releases + raw + 清单）
│   └── maven-settings.xml # Nexus 优先、aliyun 兜底
└── jenkins/               # 对应 Jenkins Pipeline 定义（可选，供任务重建）
    ├── cloudeon-compile.groovy
    └── cloudeon-build-deploy.groovy
```

## 用法

```bash
ssh fireflyer@192.168.100.103
cd /opt/ci-cache/cloudeon/terraform

export NEXUS_USER=admin
export NEXUS_PASS=<nexus密码>
export JENKINS_PASS=<jenkins密码>   # 仅 build_engine=jenkins 需要

terraform init
terraform apply -auto-approve
```

## 常用变更

| 目标 | 做法 |
|---|---|
| 换分支/版本 | `-var git_branch=main -var app_version=v2.0.1` |
| 编译交给 Jenkins | `-var build_engine=jenkins`（触发 `cloudeon-compile` 并等待，产物同路径） |
| 强制全量重建 | `-var force_rebuild=true` |
| 只编译不部署 | `-var deploy=false` |
| 换端口 | `-var deploy_port=7701` |
| 不发布 Nexus | `-var publish_nexus=false` |
| 回滚 | 改回旧 `app_version` 后重新 apply |

## 阶段与断言

| 阶段 | 资源 | 断言 |
|---|---|---|
| S1 取源码 | `terraform_data.s1_source` | `pom.xml/cloudeon-server/cloudeon-ui/cloudeon-assembly/docker` 均存在 |
| S2 配置归一 | `terraform_data.s2_patch` | 三处补丁生效且幂等（重复执行 0 变更） |
| S3 编译 | `terraform_data.s3_build` | assembly tar.gz 存在且 >50MB；Jenkins 引擎下构建结果必须 SUCCESS |
| S4 镜像 | `terraform_data.s4_image` | 镜像可 inspect；registry 中可检出不可变标签 |
| S5/S6 部署 | `terraform_data.s5_deploy` | 容器 running 且 `/actuator/health` = UP |
| S7 冒烟 | `terraform_data.s6_verify` | 首页 200 / 鉴权拦截 / 真实登录 / 带 token 业务接口 / 无启动级错误 |
| S8 发布 | `terraform_data.s7_publish` | maven-releases 与 raw 均上传成功；清单 HTTP 201 |

## 幂等

内容指纹 = sha256(阶段脚本 + maven-settings + 版本 + 分支)。
第二次 `terraform apply` 必须输出 **No changes**；否则说明有输入每次都在变。
