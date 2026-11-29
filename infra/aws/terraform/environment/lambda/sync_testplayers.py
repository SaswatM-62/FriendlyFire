"""Runs when testplayers.json is uploaded to the environment's config bucket.

Tells the VM, through SSM Run Command, to copy the new file from S3
(infra/aws/deploy/sync-testplayers.sh). The Gateway (its invite list) and the mock RSO
(who can link which Riot ID) then re-read it within about 10 seconds: no deploy, no
restart. Its output is in the VM's SSM command history and in this function's logs.
"""

import os
from typing import Any

import boto3

KEY = "testplayers.json"


def handler(event: dict[str, Any], _context: Any, ssm: Any = None) -> dict[str, Any]:
    keys = [record["s3"]["object"]["key"] for record in event.get("Records", [])]
    if KEY not in keys:
        print(f"ignored: {keys} isn't {KEY}")
        return {"sent": False}

    environment = os.environ["ENVIRONMENT"]
    instance_id = os.environ["INSTANCE_ID"]
    ssm = ssm or boto3.client("ssm")
    response = ssm.send_command(
        InstanceIds=[instance_id],
        DocumentName="AWS-RunShellScript",
        Comment=f"FriendlyFire {environment}: new test players",
        Parameters={
            "commands": [f"bash /opt/friendlyfire/sync-testplayers.sh {environment}"],
            "executionTimeout": ["120"],
        },
    )
    command_id = response["Command"]["CommandId"]
    print(f"sent SSM command {command_id} to {instance_id}")
    return {"sent": True, "commandId": command_id}
