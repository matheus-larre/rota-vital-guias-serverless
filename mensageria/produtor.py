import json, os, boto3

ENDPOINT = os.getenv("SQS_ENDPOINT", "http://localhost:9324")
FILA = os.getenv("FILA", "guias")

if ENDPOINT:
    sqs = boto3.client(
        "sqs", endpoint_url=ENDPOINT, region_name="us-east-1",
        aws_access_key_id="x", aws_secret_access_key="x")
else:
    sqs = boto3.client("sqs")
url = sqs.get_queue_url(QueueName=FILA)["QueueUrl"]

for i in range(1, 21):
    pedido = {"requisicaoId": f"R-{i:03d}", "hospital": "H-Recife"}
    sqs.send_message(QueueUrl=url, MessageBody=json.dumps(pedido))
sqs.send_message(QueueUrl=url, MessageBody=json.dumps({"hospital": "H-Recife"}))  # inválida
print("21 mensagens enviadas")
