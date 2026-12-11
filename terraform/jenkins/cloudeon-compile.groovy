pipeline {
  agent any

  options { timestamps(); timeout(time: 2, unit: 'HOURS'); buildDiscarder(logRotator(numToKeepStr: '20')) }

  parameters {
    string(name: 'VERSION', defaultValue: 'v2.0.0-beta.2', description: '版本号')
    string(name: 'GIT_BRANCH', defaultValue: 'dev2.0', description: '源码分支')
  }

  environment { CI_DIR = '/opt/ci-cache/cloudeon/ci' }

  stages {
    stage('S1 取源码') { steps { sh '"$CI_DIR/01-sync-source.sh"' } }
    stage('S2 配置归一') { steps { sh '"$CI_DIR/02-patch-config.sh"' } }
    stage('S3 编译') { steps { sh '"$CI_DIR/03-build.sh"' } }
  }

  post {
    success { echo '编译完成，产物在 /opt/ci-cache/cloudeon/src/cloudeon-assembly/target/' }
    failure { sh 'echo "编译失败，见本构建 console"' }
  }
}
