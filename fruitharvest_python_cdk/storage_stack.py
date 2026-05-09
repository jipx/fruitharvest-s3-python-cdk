from aws_cdk import CfnOutput, RemovalPolicy, Stack
from aws_cdk import aws_dynamodb as dynamodb
from aws_cdk import aws_s3 as s3
from constructs import Construct


class StorageStack(Stack):
    def __init__(self, scope: Construct, construct_id: str, **kwargs) -> None:
        super().__init__(scope, construct_id, **kwargs)

        # No auto_delete_objects=True here.
        # This avoids the CDK Custom::S3AutoDeleteObjects asset that caused your bootstrap-bucket failure.
        self.image_bucket = s3.Bucket(
            self,
            "ProductImageBucket",
            block_public_access=s3.BlockPublicAccess.BLOCK_ALL,
            encryption=s3.BucketEncryption.S3_MANAGED,
            enforce_ssl=True,
            versioned=True,
            removal_policy=RemovalPolicy.RETAIN,
        )

        self.products_table = dynamodb.Table(
            self,
            "ProductsTable",
            partition_key=dynamodb.Attribute(
                name="productId",
                type=dynamodb.AttributeType.STRING,
            ),
            billing_mode=dynamodb.BillingMode.PAY_PER_REQUEST,
            removal_policy=RemovalPolicy.RETAIN,
        )

        self.products_table.add_global_secondary_index(
            index_name="sku-index",
            partition_key=dynamodb.Attribute(
                name="sku",
                type=dynamodb.AttributeType.STRING,
            ),
        )

        self.inventory_table = dynamodb.Table(
            self,
            "InventoryTable",
            partition_key=dynamodb.Attribute(
                name="productId",
                type=dynamodb.AttributeType.STRING,
            ),
            sort_key=dynamodb.Attribute(
                name="warehouseId",
                type=dynamodb.AttributeType.STRING,
            ),
            billing_mode=dynamodb.BillingMode.PAY_PER_REQUEST,
            removal_policy=RemovalPolicy.RETAIN,
        )

        self.idempotency_table = dynamodb.Table(
            self,
            "IdempotencyTable",
            partition_key=dynamodb.Attribute(
                name="idempotencyKey",
                type=dynamodb.AttributeType.STRING,
            ),
            time_to_live_attribute="expiresAt",
            billing_mode=dynamodb.BillingMode.PAY_PER_REQUEST,
            removal_policy=RemovalPolicy.RETAIN,
        )

        CfnOutput(self, "ProductImageBucketName", value=self.image_bucket.bucket_name)
        CfnOutput(self, "ProductsTableName", value=self.products_table.table_name)
        CfnOutput(self, "InventoryTableName", value=self.inventory_table.table_name)
        CfnOutput(self, "IdempotencyTableName", value=self.idempotency_table.table_name)
