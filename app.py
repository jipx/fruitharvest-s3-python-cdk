#!/usr/bin/env python3
import os

import aws_cdk as cdk

from fruitharvest_python_cdk.backend_stack import BackendStack
from fruitharvest_python_cdk.frontend_stack import FrontendStack
from fruitharvest_python_cdk.network_stack import NetworkStack
from fruitharvest_python_cdk.storage_stack import StorageStack


app = cdk.App()

# Default to Singapore. Override with CDK_DEFAULT_REGION or: cdk deploy -c region=ap-northeast-1
region = app.node.try_get_context("region") or os.environ.get("CDK_DEFAULT_REGION") or "ap-southeast-1"
account = os.environ.get("CDK_DEFAULT_ACCOUNT")

env = cdk.Environment(account=account, region=region)

network = NetworkStack(app, "FruitHarvestNetworkStack", env=env)
storage = StorageStack(app, "FruitHarvestStorageStack", env=env)
certificate_arn = app.node.try_get_context("certificateArn")

backend = BackendStack(
    app,
    "FruitHarvestBackendStack",
    env=env,
    vpc=network.vpc,
    image_bucket=storage.image_bucket,
    products_table=storage.products_table,
    inventory_table=storage.inventory_table,
    idempotency_table=storage.idempotency_table,
)

FrontendStack(
    app,
    "FruitHarvestFrontendStack",
    env=env,
    api_url=backend.api_url,
)

app.synth()
