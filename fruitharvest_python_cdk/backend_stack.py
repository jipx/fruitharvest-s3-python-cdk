from pathlib import Path

from aws_cdk import CfnOutput, Duration, Stack
from aws_cdk import aws_autoscaling as autoscaling
from aws_cdk import aws_ec2 as ec2
from aws_cdk import aws_elasticloadbalancingv2 as elbv2
from aws_cdk import aws_iam as iam
from constructs import Construct


class BackendStack(Stack):
    def __init__(
        self,
        scope: Construct,
        construct_id: str,
        *,
        vpc: ec2.IVpc,
        image_bucket,
        products_table,
        inventory_table,
        idempotency_table,
        **kwargs,
    ) -> None:
        super().__init__(scope, construct_id, **kwargs)

        alb_sg = ec2.SecurityGroup(
            self,
            "AlbSecurityGroup",
            vpc=vpc,
            allow_all_outbound=True,
            description="Allow HTTP traffic from the internet to ALB",
        )
        alb_sg.add_ingress_rule(
            ec2.Peer.any_ipv4(),
            ec2.Port.tcp(80),
            "HTTP from internet",
        )

        app_sg = ec2.SecurityGroup(
            self,
            "AppSecurityGroup",
            vpc=vpc,
            allow_all_outbound=True,
            description="Allow HTTP traffic from ALB to backend EC2 only",
        )
        app_sg.add_ingress_rule(
            alb_sg,
            ec2.Port.tcp(80),
            "HTTP from ALB only",
        )

        role = iam.Role(
            self,
            "Ec2BackendRole",
            assumed_by=iam.ServicePrincipal("ec2.amazonaws.com"),
            managed_policies=[
                iam.ManagedPolicy.from_aws_managed_policy_name("AmazonSSMManagedInstanceCore"),
                iam.ManagedPolicy.from_aws_managed_policy_name("CloudWatchAgentServerPolicy"),
            ],
        )

        image_bucket.grant_read_write(role)
        products_table.grant_read_write_data(role)
        inventory_table.grant_read_write_data(role)
        idempotency_table.grant_read_write_data(role)

        user_data_path = Path(__file__).resolve().parent.parent / "user_data" / "ec2_userdata.sh"
        user_data_script = user_data_path.read_text(encoding="utf-8")
        user_data_script = (
            user_data_script
            .replace("__AWS_REGION__", Stack.of(self).region)
            .replace("__S3_BUCKET_NAME__", image_bucket.bucket_name)
            .replace("__PRODUCTS_TABLE__", products_table.table_name)
            .replace("__INVENTORY_TABLE__", inventory_table.table_name)
            .replace("__IDEMPOTENCY_TABLE__", idempotency_table.table_name)
        )

        launch_template = ec2.LaunchTemplate(
            self,
            "BackendLaunchTemplate",
            machine_image=ec2.MachineImage.latest_amazon_linux2023(),
            instance_type=ec2.InstanceType("t3.micro"),
            role=role,
            security_group=app_sg,
            user_data=ec2.UserData.custom(user_data_script),
            require_imdsv2=True,
        )

        asg = autoscaling.AutoScalingGroup(
            self,
            "BackendAsg",
            vpc=vpc,
            launch_template=launch_template,
            min_capacity=2,
            desired_capacity=2,
            max_capacity=4,
            vpc_subnets=ec2.SubnetSelection(subnet_type=ec2.SubnetType.PRIVATE_WITH_EGRESS),
            health_check=autoscaling.HealthCheck.elb(grace=Duration.minutes(5)),
        )

        asg.scale_on_cpu_utilization(
            "CpuScaling",
            target_utilization_percent=65,
        )

        alb = elbv2.ApplicationLoadBalancer(
            self,
            "BackendAlb",
            vpc=vpc,
            internet_facing=True,
            security_group=alb_sg,
            vpc_subnets=ec2.SubnetSelection(subnet_type=ec2.SubnetType.PUBLIC),
        )

        listener = alb.add_listener(
            "HttpListener",
            port=80,
            open=False,
        )

        listener.add_targets(
            "BackendTargets",
            port=80,
            targets=[asg],
            health_check=elbv2.HealthCheck(
                path="/health",
                healthy_http_codes="200",
                interval=Duration.seconds(30),
                timeout=Duration.seconds(5),
            ),
        )

        self.alb_dns_name = alb.load_balancer_dns_name
        self.api_url = f"http://{alb.load_balancer_dns_name}"

        CfnOutput(self, "BackendAlbDnsName", value=alb.load_balancer_dns_name)
        CfnOutput(self, "BackendAlbUrl", value=self.api_url)
