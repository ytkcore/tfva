#!/bin/bash
set -e

# 1. 시스템 기본 설정 (상동)
export DEBIAN_FRONTEND=noninteractive
apt-get update && apt-get upgrade -y
apt-get install -y curl wget vim git jq net-tools ca-certificates gnupg lsb-release apt-transport-https software-properties-common

# 커널 파라미터 및 모듈 설정
cat <<EOF > /etc/sysctl.d/99-rke2.conf
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
vm.overcommit_memory = 1
kernel.panic = 10
kernel.panic_on_oops = 1
EOF
sysctl -p /etc/sysctl.d/99-rke2.conf

cat <<EOF > /etc/modules-load.d/rke2.conf
br_netfilter
overlay
EOF
modprobe br_netfilter
modprobe overlay
swapoff -a
sed -i '/ swap / s/^/#/' /etc/fstab

# 2. RKE2 설정 (Agent 모드)
mkdir -p /etc/rancher/rke2
cat <<EOF > /etc/rancher/rke2/config.yaml
token: ${cluster_token}
server: ${server_url} # NLB 주소
profile: ${cis_profile}

cloud-provider-name: ${cloud_provider}
cloud-provider-config: /etc/rancher/rke2/cloud-provider-config

# 노드 레이블 동적 할당 (Terraform loop로 주입됨)
node-label:
%{ for label in split(",", node_labels) ~}
  - "${label}"
%{ endfor ~}

kubelet-arg:
  - "max-pods=110"
  - "eviction-hard=memory.available<500Mi,nodefs.available<10%"
  - "system-reserved=cpu=250m,memory=512Mi"
  - "kube-reserved=cpu=250m,memory=512Mi"
EOF

# Cloud Provider Config
cat <<EOF > /etc/rancher/rke2/cloud-provider-config
[Global]
Zone=${region}a
KubernetesClusterTag=${cluster_name}
DisableSecurityGroupIngress=true
EOF

# 3. Control Plane 대기
echo "Waiting for control plane to be available..."
until curl -k -s ${server_url}; do
  echo "Waiting for server..."
  sleep 10
done

# 4. RKE2 Agent 설치 및 실행
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=${rke2_version} INSTALL_RKE2_TYPE=agent sh -
systemctl enable rke2-agent.service
systemctl start rke2-agent.service

# 5. 환경변수 설정
cat <<'EOF' >> /etc/profile.d/rke2.sh
export PATH=$PATH:/var/lib/rancher/rke2/bin
EOF
source /etc/profile.d/rke2.sh

echo "RKE2 worker node joined successfully!"