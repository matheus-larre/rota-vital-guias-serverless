import json, os, time, boto3
from datetime import datetime

# Endereço da fila: ElasticMQ local por padrão. Para o Amazon SQS de verdade (Caminho B),
# rode com SQS_ENDPOINT="" e as credenciais configuradas no aws configure.
ENDPOINT = os.getenv("SQS_ENDPOINT", "http://localhost:9324")
FILA = os.getenv("FILA", "guias")
DURACAO = float(os.getenv("DURACAO_SEGUNDOS", "0"))  # 0 = roda até Ctrl+C

if ENDPOINT:
    sqs = boto3.client(
        "sqs", endpoint_url=ENDPOINT, region_name="us-east-1",
        aws_access_key_id="x", aws_secret_access_key="x")
else:
    sqs = boto3.client("sqs")
url = sqs.get_queue_url(QueueName=FILA)["QueueUrl"]


def agora():
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


def processar(pedido):
    if "requisicaoId" not in pedido:
        raise ValueError("mensagem sem requisicaoId")
    print(agora(), os.getpid(), "guia G-" + pedido["requisicaoId"], pedido.get("hospital"), flush=True)


print(agora(), os.getpid(), "consumidor ouvindo a fila", FILA, flush=True)
inicio = time.monotonic()
while not DURACAO or time.monotonic() - inicio < DURACAO:
    resp = sqs.receive_message(
        QueueUrl=url, MaxNumberOfMessages=10, WaitTimeSeconds=10,
        MessageSystemAttributeNames=["ApproximateReceiveCount"],
        AttributeNames=["ApproximateReceiveCount"])
    for m in resp.get("Messages", []):
        try:
            processar(json.loads(m["Body"]))
            # só apaga depois de processar: se o processo cair antes daqui,
            # a mensagem volta para a fila depois do visibility timeout
            sqs.delete_message(QueueUrl=url, ReceiptHandle=m["ReceiptHandle"])
        except Exception as e:
            print(agora(), os.getpid(), "falhou; volta para a fila:", e, m.get("Attributes"), flush=True)
print(agora(), os.getpid(), "consumidor encerrado", flush=True)
