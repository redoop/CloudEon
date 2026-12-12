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
├── k8s.tf                 # K8S 接入（kind 容器模拟 K8S → 注册 CloudEon → 绑定节点）
├── k8s-scripts/           # K1–K3 阶段脚本（独立目录，不影响应用流水线指纹）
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
│   ├── maven-settings.xml # Nexus 优先、aliyun 兜底
│   └── 20-backup-images.sh# 镜像备份：导出 tar.gz 并上传 Nexus raw（按需执行）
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

---

## K8S 接入（kind 容器模拟）

| 阶段 | 资源 | 脚本 | 断言 |
|---|---|---|---|
| K1 建集群 | `terraform_data.k8s_kind_cluster` | `k8s-scripts/10-kind-cluster.sh` | 控制面 Ready；CloudEon 版 kubeconfig 可用（不重建已有集群） |
| K0 扩容 | `terraform_data.k8s_add_worker` | `k8s-scripts/15-kind-add-worker.sh` | worker 数 = `kind_worker_count`；新节点 Ready 且 ssd 就绪 |
| K2 节点纳管 | `terraform_data.k8s_node_ssh` | `k8s-scripts/11-kind-nodes-ssh.sh` | 每个 worker 的 sshd 监听 22；CloudEon 容器可连通节点 22 |
| K3 注册 | `terraform_data.k8s_register` | `k8s-scripts/12-cloudeon-register.sh` | CloudEon 中集群存在且绑定节点数 = worker 数 |
| K4 监控归一 | `terraform_data.k8s_monitor_config` | `k8s-scripts/13-cloudeon-monitor-config.sh` | 集群 GLOBAL 的 `global.monitor.type` = 期望值（默认 NONE） |
| K5 监控前置 | `terraform_data.k8s_monitoring_prep` | `k8s-scripts/14-monitoring-prep.sh` | `monitoring` 命名空间存在；certgen/KSM 镜像在各 worker 可命中；`image.registry.proxy.k8s` = `registry.k8s.io` |

要点：

- **扩 worker**：kind 不支持热加节点，K0 按 kind 节点规格创建容器后 `kubeadm join`。两个关键点：容器必须带独立 `/var` 卷（否则 containerd 跑在 overlay 上会报 `failed to mount rootfs component`）；同名节点重建后要删掉旧 sandbox pod 让控制器重建。
- **K8S 版本必须 < 1.33**：CloudEon 内置 fabric8 解析不了 `/version` 里新增的 `emulationMajor`，默认用 `v1.29.0`。
- kind API 用 `networking.apiServerAddress: 0.0.0.0` + 固定端口（默认 16443），否则只有 `127.0.0.1`，CloudEon 容器访问不到。
- kind 证书不含宿主 IP，给 CloudEon 的 kubeconfig 用 `insecure-skip-tls-verify: true`。
- kind 节点默认没有 sshd，K2 会安装并设置 root 口令（CloudEon 节点绑定只支持密码认证）。
- K2 会把 CloudEon 容器接入 `kind` 网络；`scripts/05-deploy.sh` 也做了同样的兜底，容器重建后自动重连。
- 关闭该能力：`-var add_k8s_cluster=false`。
- **monitoring 命名空间**：kube-prometheus-stack 的渲染清单里直接引用了 `monitoring` 命名空间下的 Secret，K1 会预先创建，否则会出现 `namespaces "monitoring" not found`。
- **镜像 registry**：栈模板默认 `image.registry.proxy.k8s=k8s-gcr.libcuda.so` 已失效（EOF），且 `jkroepke/kube-webhook-certgen` 上游在 `ghcr.io`。K5 会把该配置改为 `registry.k8s.io`，并预拉 certgen/KSM 镜像后打上对应路径，命中节点本地镜像。
- **监控方案**：`cloudeon_monitor_type` 默认 `NONE`。若保持默认的 `INTERNAL_HELM_KUBE_PROMETHEUS` 而集群未装 kube-prometheus-stack，服务初始化的「应用角色相关监控配置」任务会因缺 ServiceMonitor/PrometheusRule CRD 失败（ZooKeeper 首次初始化即卡在此处）。

---

## 镜像备份（按需）

把 CloudEon 服务相关镜像归档到 Nexus raw：`raw/cloudeon/images/*.tar.gz`。

```bash
export NEXUS_USER=admin NEXUS_PASS=***
/opt/ci-cache/cloudeon/terraform/scripts/20-backup-images.sh
```

实现要点：

- **两条产线**：kind 预置镜像（`registry.k8s.io/*`、`docker.io/kindest/*`）从节点 `ctr images export`；
  其余镜像因节点 containerd 开启 `discard_unpacked_layers`（层已被丢弃）改用 `skopeo` 从源仓库直接归档。
- **源站选择**：`quay.io` 直连常卡住，自动切 `quay.m.daocloud.io`；单张镜像有 300s 超时保护，避免整批阻塞。
- **幂等**：目标已存在且 >1MB 跳过；存在但过小（历史失败产物）先删除再补传。
- 输出 `manifest-<时间戳>.json`，记录每张镜像的 Nexus 地址、大小与 sha256。
