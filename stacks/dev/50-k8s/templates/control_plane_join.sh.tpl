#!/bin/bash
set -e

# 1. 시스템 기본 설정 (Bootstrap과 동일)
export DEBIAN_FRONTEND=noninteractive
apt-get update && apt-get upgrade -y
apt-get install -y curl wget vim git jq net-tools ca-certificates gnupg lsb-release apt-transport-https software-properties-common

# 커널 설정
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

# 2. RKE2 설정 (Join 모드)
mkdir -p /etc/rancher/rke2
cat <<EOF > /etc/rancher/rke2/config.yaml
token: ${cluster_token}
server: ${server_url}  # Bootstrap 노드 또는 NLB 주소
write-kubeconfig-mode: "0644"
profile: ${cis_profile}

%{ if enable_encryption }
secrets-encryption: true
%{ endif }

cloud-provider-name: ${cloud_provider}
cloud-provider-config: /etc/rancher/rke2/cloud-provider-config

tls-san:
  - $(hostname)
  - $(hostname -I | awk '{print $1}')

cni:
  - calico

kubelet-arg:
  - "max-pods=110"
  - "eviction-hard=memory.available<500Mi,nodefs.available<10%"
  - "system-reserved=cpu=250m,memory=512Mi"
EOF

# Cloud Provider Config
cat <<EOF > /etc/rancher/rke2/cloud-provider-config
[Global]
Zone=${region}a
KubernetesClusterTag=${cluster_name}
DisableSecurityGroupIngress=true
EOF

# 3. Bootstrap 서버 대기
echo "Waiting for bootstrap server to be available..."
until curl -k -s ${server_url}; do
  echo "Waiting for server..."
  sleep 10
done

# 4. RKE2 Server 설치 및 실행 (Join)
curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=${rke2_version} INSTALL_RKE2_TYPE=server sh -
systemctl enable rke2-server.service
systemctl start rke2-server.service

# 5. 대기 및 레이블링
echo "Waiting for node to be ready..."
timeout 300 bash -c 'until [ -f /etc/rancher/rke2/rke2.yaml ]; do sleep 5; done'
mkdir -p ~/.kube
ln -sf /etc/rancher/rke2/rke2.yaml ~/.kube/config

# kubectl 설치 및 레이블링 (옵션)
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl

/usr/local/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml \
  label node $(hostname) node-role.kubernetes.io/control-plane=true \
  --overwrite || true

echo "RKE2 control plane node joined successfully!"