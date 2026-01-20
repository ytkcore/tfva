resource "aws_instance" "worker" {
  count         = var.worker_count
  ami           = data.aws_ami.ubuntu.id
  instance_type = var.instance_type

  # Round Robin: 0->a, 1->c, 2->a, 3->c
  subnet_id = var.target_private_subnet_ids[count.index % length(var.target_private_subnet_ids)]

  vpc_security_group_ids = [aws_security_group.worker.id]
  iam_instance_profile   = aws_iam_instance_profile.worker.name

  root_block_device {
    volume_size = 100
    volume_type = "gp3"
    encrypted   = true
  }

  user_data = base64encode(templatefile("${path.module}/templates/worker_node.sh.tpl", {
    rke2_version   = var.rke2_version
    cluster_token  = local.cluster_token
    server_url     = "https://${aws_lb.k8s_api.dns_name}:9345"
    cluster_name   = var.cluster_name
    cis_profile    = "hardened"
    cloud_provider = "aws"
    region         = var.aws_region
    node_labels    = "topology.kubernetes.io/zone=${element(["a", "c"], count.index % 2)}"
  }))

  tags = {
    Name = "${var.cluster_name}-worker-${count.index + 1}"
    Role = "worker"
  }

  depends_on = [aws_lb.k8s_api]
}
