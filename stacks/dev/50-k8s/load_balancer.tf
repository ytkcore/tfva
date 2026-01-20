resource "aws_lb" "k8s_api" {
  name                             = "${var.cluster_name}-api-nlb"
  load_balancer_type               = "network"
  subnets                          = var.target_public_subnet_ids
  security_groups                  = [aws_security_group.lb.id]
  enable_cross_zone_load_balancing = true
}

resource "aws_lb_target_group" "api_6443" {
  name     = "${var.cluster_name}-api-tg"
  port     = 6443
  protocol = "TCP"
  vpc_id   = var.target_vpc_id
}

resource "aws_lb_target_group" "rke2_9345" {
  name     = "${var.cluster_name}-rke2-tg"
  port     = 9345
  protocol = "TCP"
  vpc_id   = var.target_vpc_id
}

resource "aws_lb_listener" "api_6443" {
  load_balancer_arn = aws_lb.k8s_api.arn
  port              = 6443
  protocol          = "TCP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api_6443.arn
  }
}

resource "aws_lb_listener" "rke2_9345" {
  load_balancer_arn = aws_lb.k8s_api.arn
  port              = 9345
  protocol          = "TCP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.rke2_9345.arn
  }
}

# Attach Bootstrap
resource "aws_lb_target_group_attachment" "bs_6443" {
  target_group_arn = aws_lb_target_group.api_6443.arn
  target_id        = aws_instance.cp_bootstrap.id
  port             = 6443
}
resource "aws_lb_target_group_attachment" "bs_9345" {
  target_group_arn = aws_lb_target_group.rke2_9345.arn
  target_id        = aws_instance.cp_bootstrap.id
  port             = 9345
}

# Attach Members
resource "aws_lb_target_group_attachment" "mb_6443" {
  count            = length(aws_instance.cp_members)
  target_group_arn = aws_lb_target_group.api_6443.arn
  target_id        = aws_instance.cp_members[count.index].id
  port             = 6443
}
resource "aws_lb_target_group_attachment" "mb_9345" {
  count            = length(aws_instance.cp_members)
  target_group_arn = aws_lb_target_group.rke2_9345.arn
  target_id        = aws_instance.cp_members[count.index].id
  port             = 9345
}
