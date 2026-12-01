#!/usr/bin/env bash
# Roda os Passos 2 e 5 da Atividade 2 (e o opcional da DLQ) e salva as saídas em evidencias/.
# Usado pelo GitHub Actions (.github/workflows/mensageria.yml); também roda em Linux/macOS/WSL/Git Bash
# com Docker, AWS CLI v2, Python 3.12 e boto3.
set -uo pipefail
cd "$(dirname "$0")/.."
EV=evidencias
mkdir -p "$EV"
export AWS_ACCESS_KEY_ID=x AWS_SECRET_ACCESS_KEY=x AWS_DEFAULT_REGION=us-east-1 PYTHONUNBUFFERED=1
EP=http://localhost:9324
cmd() { echo "\$ $*"; "$@"; echo; }

# 00 versões
{ cmd docker --version; cmd aws --version; cmd python --version; cmd python -c "import boto3; print('boto3', boto3.__version__)"; } > "$EV/00-versoes.txt" 2>&1

# 01 subir a fila e criar a fila guias com visibility timeout de 15 s
{ echo "\$ docker run --rm -d --name elasticmq -p 9324:9324 softwaremill/elasticmq-native"
  docker run --rm -d --name elasticmq -p 9324:9324 softwaremill/elasticmq-native; echo
  for _ in $(seq 1 60); do aws sqs list-queues --endpoint-url $EP >/dev/null 2>&1 && break; sleep 1; done
  cmd docker ps --filter name=elasticmq
  cmd aws sqs create-queue --queue-name guias --attributes VisibilityTimeout=15 --endpoint-url $EP
  URL=$(aws sqs get-queue-url --queue-name guias --endpoint-url $EP --query QueueUrl --output text)
  cmd aws sqs get-queue-attributes --queue-url "$URL" --attribute-names VisibilityTimeout QueueArn --endpoint-url $EP
} > "$EV/01-fila.txt" 2>&1
URL=$(aws sqs get-queue-url --queue-name guias --endpoint-url $EP --query QueueUrl --output text)

# 02 um consumidor
DURACAO_SEGUNDOS=70 python consumidor.py > "$EV/02-um-consumidor.txt" 2>&1 & C1=$!
sleep 3
{ echo "\$ python produtor.py"; python produtor.py; } > "$EV/02-produtor.txt" 2>&1
wait $C1
{ echo "Fila depois do experimento (a inválida continua lá, esperando o visibility timeout):"
  cmd aws sqs get-queue-attributes --queue-url "$URL" --endpoint-url $EP \
      --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible
} >> "$EV/02-um-consumidor.txt" 2>&1

# 03 dois consumidores (fila limpa antes)
aws sqs purge-queue --queue-url "$URL" --endpoint-url $EP; sleep 2
DURACAO_SEGUNDOS=40 python consumidor.py > "$EV/03-consumidor-A.txt" 2>&1 & CA=$!
DURACAO_SEGUNDOS=40 python consumidor.py > "$EV/03-consumidor-B.txt" 2>&1 & CB=$!
sleep 3
{ echo "\$ python produtor.py"; python produtor.py; } > "$EV/03-produtor.txt" 2>&1
wait $CA $CB
PA=$(awk 'NR==1{print $2}' "$EV/03-consumidor-A.txt"); PB=$(awk 'NR==1{print $2}' "$EV/03-consumidor-B.txt")
{ echo "Consumidor A = PID $PA: $(grep -c 'guia G-' "$EV/03-consumidor-A.txt") guias"
  echo "Consumidor B = PID $PB: $(grep -c 'guia G-' "$EV/03-consumidor-B.txt") guias"
  echo; echo "Linha do tempo das guias (os dois terminais juntos, ordenados pelo horário):"
  cat "$EV/03-consumidor-A.txt" "$EV/03-consumidor-B.txt" | grep 'guia G-' | sort
  echo; echo "Mensagem inválida:"
  cat "$EV/03-consumidor-A.txt" "$EV/03-consumidor-B.txt" | grep 'falhou' | sort
} > "$EV/03-resumo.txt"

# 04 opcional: DLQ com maxReceiveCount = 3
{ cmd aws sqs create-queue --queue-name guias-dlq --endpoint-url $EP
  DLQ_URL=$(aws sqs get-queue-url --queue-name guias-dlq --endpoint-url $EP --query QueueUrl --output text)
  DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --endpoint-url $EP --query Attributes.QueueArn --output text)
  printf '{"VisibilityTimeout":"15","RedrivePolicy":"{\\"deadLetterTargetArn\\":\\"%s\\",\\"maxReceiveCount\\":\\"3\\"}"}' "$DLQ_ARN" > /tmp/atributos-dlq.json
  echo "\$ cat atributos-dlq.json"; cat /tmp/atributos-dlq.json; echo; echo
  cmd aws sqs create-queue --queue-name guias-com-dlq --attributes file:///tmp/atributos-dlq.json --endpoint-url $EP
} > "$EV/04-dlq-filas.txt" 2>&1
DLQ_URL=$(aws sqs get-queue-url --queue-name guias-dlq --endpoint-url $EP --query QueueUrl --output text)
DURACAO_SEGUNDOS=65 FILA=guias-com-dlq python consumidor.py > "$EV/04-dlq-consumidor.txt" 2>&1 & CD=$!
sleep 3
FILA=guias-com-dlq python produtor.py > /dev/null 2>&1
wait $CD
{ echo "Depois de 3 tentativas, a inválida foi para a DLQ:"
  cmd aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names ApproximateNumberOfMessages --endpoint-url $EP
  cmd aws sqs receive-message --queue-url "$DLQ_URL" --attribute-names All --endpoint-url $EP
} >> "$EV/04-dlq-consumidor.txt" 2>&1

docker stop elasticmq > /dev/null
echo "Evidências geradas:"; ls -1 "$EV"
