terraform {
  required_version = ">= 1.4.0"

  # 说明：仅使用内建 terraform_data 资源驱动阶段脚本，
  # 不依赖 registry.terraform.io 外部 provider（目标机对公网出口不稳定）。
}
