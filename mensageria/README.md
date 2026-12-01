Nome: Matheus Rodrigues Larré\
Curso: Análise e Desenvolvimento de Sistemas\
Instituição: CESAR School\
Turma: ADS - Regular\
Disciplina: Infraestrutura de Software\
Tema: Atividade individual 2 (Unidade II) · Mensageria

# Rota Vital · Fila de guias de transporte (SQS com ElasticMQ)

Um produtor publica pedidos de guia de transporte numa fila compatível com o Amazon SQS. Consumidores retiram as mensagens, geram a guia e só então confirmam, apagando a mensagem. Esta atividade fica nesta pasta do mesmo repositório da Atividade 1, como o enunciado permite.

## Caminho escolhido

**Caminho A: ElasticMQ local em Docker**, sem conta na AWS. Python 3.12 com boto3.

Como eu não tinha uma máquina com Docker disponível no dia, rodei os passos do Caminho A numa máquina Linux do **GitHub Actions** (workflow `.github/workflows/mensageria.yml`). O ElasticMQ, a AWS CLI e os scripts rodam nessa máquina, sem nada na AWS. O script `scripts/experimentos.sh` executa os passos na ordem do roteiro e grava cada saída em `evidencias/`. A execução fica registrada na aba Actions do repositório: [execução da mensageria](https://github.com/matheus-larre/rota-vital-guias-serverless/actions/runs/46725675180). O conteúdo de `evidencias/` é o mesmo que aparece no log dessa execução, no passo "Mostrar as evidências no log".

| Ferramenta | Versão usada |
|---|---|
| Docker | 29.4.2 |
| ElasticMQ | `softwaremill/elasticmq-native:latest` |
| AWS CLI | 2.42.1 |
| Python | 3.12.16 |
| boto3 | 1.44.17 |

## Estrutura

```
mensageria/
├── consumidor.py          # recebe, processa e só depois apaga a mensagem
├── produtor.py            # publica 20 pedidos válidos e 1 inválido
├── requirements.txt       # boto3
├── scripts/
│   └── experimentos.sh    # sobe a fila e roda os experimentos, gravando as saídas
└── evidencias/            # saídas de cada passo
```

O código é o do roteiro, com quatro acréscimos pequenos:

- o endereço e o nome da fila vêm de variáveis de ambiente (`SQS_ENDPOINT` e `FILA`), com o ElasticMQ e a fila `guias` como padrão;
- cada linha do consumidor mostra o horário com milissegundos, para dar para medir o visibility timeout;
- `DURACAO_SEGUNDOS` faz o consumidor parar sozinho, o que o script precisa para rodar sem Ctrl+C;
- o `receive_message` pede o `ApproximateReceiveCount` pelos dois nomes de parâmetro, o novo (`MessageSystemAttributeNames`) e o antigo (`AttributeNames`).

## Como rodar

Pré-requisitos: Docker, AWS CLI v2, Python 3.12 e `pip install -r requirements.txt`. No Windows, usar Git Bash ou WSL. Todos os comandos rodam dentro da pasta `mensageria/`.

### 1. Subir a fila

Terminal 1:

```bash
docker run --rm -p 9324:9324 softwaremill/elasticmq-native
```

Terminal 2:

```bash
export AWS_ACCESS_KEY_ID=x AWS_SECRET_ACCESS_KEY=x AWS_DEFAULT_REGION=us-east-1
aws sqs create-queue --queue-name guias --attributes VisibilityTimeout=15 \
    --endpoint-url http://localhost:9324
```

### 2. Um consumidor

```bash
python consumidor.py      # terminal 2
python produtor.py        # terminal 3
```

### 3. Dois consumidores

Parar o consumidor, limpar a fila e abrir dois terminais com o consumidor:

```bash
aws sqs purge-queue --queue-url http://localhost:9324/000000000000/guias --endpoint-url http://localhost:9324
python consumidor.py      # terminal 2
python consumidor.py      # terminal 3
python produtor.py        # terminal 4
```

### 4. Opcional: DLQ

```bash
aws sqs create-queue --queue-name guias-dlq --endpoint-url http://localhost:9324
aws sqs create-queue --queue-name guias-com-dlq --endpoint-url http://localhost:9324 --attributes \
  '{"VisibilityTimeout":"15","RedrivePolicy":"{\"deadLetterTargetArn\":\"arn:aws:sqs:elasticmq:000000000000:guias-dlq\",\"maxReceiveCount\":\"3\"}"}'
FILA=guias-com-dlq python consumidor.py
FILA=guias-com-dlq python produtor.py
```

### Tudo de uma vez

```bash
bash scripts/experimentos.sh
```

O script sobe o ElasticMQ em segundo plano e roda os três experimentos, com os consumidores parando sozinhos. No GitHub, o mesmo script roda em **Actions → Mensageria (ElasticMQ) → Run workflow**.

### Caminho B (Amazon SQS)

O código já está pronto para isso: basta rodar com `SQS_ENDPOINT=""`, com as chaves configuradas no `aws configure` e com a região da fila. Não testei esse caminho.

## Resultados

| Experimento | O que observei |
|---|---|
| Fila | `guias` criada com `VisibilityTimeout: 15` ([01-fila.txt](evidencias/01-fila.txt)) |
| Produtor | "21 mensagens enviadas": 20 válidas e 1 inválida, sem `requisicaoId` ([02-produtor.txt](evidencias/02-produtor.txt)) |
| Um consumidor | As 20 guias, de G-R-001 a G-R-020, saíram em ordem em cerca de 30 ms. A inválida falhou 5 vezes, às 19:23:20, 19:23:35, 19:23:50, 19:24:05 e 19:24:20, sempre 15 s depois, com `ApproximateReceiveCount` subindo de 1 a 5 ([02-um-consumidor.txt](evidencias/02-um-consumidor.txt)) |
| Dois consumidores | O PID 2564 gerou 11 guias e o PID 2565 gerou 9. A ordem global não foi mantida: por exemplo, a G-R-005 saiu antes da G-R-004, e a G-R-011 antes da G-R-008. A inválida alternou entre os dois a cada tentativa: 2564, 2565, 2564, 2565 ([03-resumo.txt](evidencias/03-resumo.txt)) |
| DLQ (opcional) | Com `maxReceiveCount` = 3, a inválida falhou 3 vezes e depois parou de aparecer. Ela foi para a `guias-dlq`, com `DeadLetterQueueSourceArn` apontando para a fila de origem ([04-dlq-consumidor.txt](evidencias/04-dlq-consumidor.txt)) |

## Respostas

**Q1. Por que o consumidor só apaga a mensagem depois de processar? O que aconteceria se apagasse antes?**

Porque apagar é a confirmação de que o trabalho foi feito. Enquanto o consumidor não chama o `delete_message`, a mensagem continua na fila, só que invisível. Se o consumidor cair no meio do processamento, ela volta depois do visibility timeout e outro consumidor pega. Se apagasse antes de processar e o programa caísse logo depois, ou o processamento desse erro, a mensagem sumiria sem a guia ter sido gerada. No Rota Vital, seria um hospital esperando uma guia que nunca vai sair. Foi o que vi com a mensagem inválida: como deu erro, ela não foi apagada e voltou.

**Q2. Com dois consumidores, como as mensagens se dividiram? A ordem foi mantida? O que a documentação do SQS diz sobre ordem nas filas padrão?**

Dividiram quase meio a meio, sem nenhuma coordenação entre os dois: 11 guias no PID 2564 e 9 no PID 2565. Cada consumidor pega o que estiver disponível quando chama o `receive_message`, e uma mensagem entregue a um fica invisível para o outro. Assim, nenhuma guia saiu duplicada nesse teste. A ordem não foi mantida: a G-R-005 foi processada antes da G-R-004, e a G-R-011 antes da G-R-008. Até a mensagem inválida alternou entre os dois a cada reentrega.

A documentação do SQS diz que a fila padrão faz ordenação de "melhor esforço": normalmente entrega na ordem em que as mensagens chegaram, mas não garante, e com vários consumidores a ordem de processamento se perde de qualquer jeito. Quando a ordem é obrigatória, o caminho é a fila FIFO, que garante a ordem dentro de um mesmo grupo de mensagens (`MessageGroupId`).

**Q3. A mesma mensagem pode chegar duas vezes. O que isso exige do consumidor? Como vocês o tornariam idempotente?**

O consumidor precisa ser idempotente: processar a mesma mensagem duas vezes tem que dar o mesmo resultado que processar uma vez. Ou seja, não pode gerar duas guias para a mesma requisição. Isso acontece, por exemplo, se o consumidor gerar a guia e cair antes do `delete_message`: a mensagem volta e é processada de novo.

No Rota Vital eu usaria o `requisicaoId` como chave. A tabela de guias teria uma restrição `UNIQUE` em `requisicao_id`, e o consumidor faria o insert dentro de uma transação. Se a guia já existir, ele não cria outra, só apaga a mensagem e segue. Assim, a segunda entrega vira uma operação sem efeito. É a mesma ideia da chave de idempotência que usamos na saga da Parte 2.

**Q4. Expliquem o visibility timeout com o que viram na mensagem inválida. Para que serve uma DLQ?**

Quando um consumidor recebe uma mensagem, ela não sai da fila: fica invisível para os outros pelo visibility timeout, que aqui é de 15 s. Se ninguém apagar nesse tempo, ela volta a ficar visível. Com a inválida deu para ver isso pelos horários. Ela falhou às 19:23:20.238 e voltou às 19:23:35.257, depois às 19:23:50.277, 19:24:05.297 e 19:24:20.317. São 15 s entre cada tentativa, com o `ApproximateReceiveCount` subindo de 1 a 5. Sem nada que a tire dali, ela ficaria voltando para sempre, gastando processamento e poluindo o log.

A DLQ (fila de mensagens mortas) é o lugar para onde vai a mensagem que falhou um número máximo de vezes. No teste opcional, com `maxReceiveCount` = 3, a inválida falhou 3 vezes e foi para a `guias-dlq`, o que limpou a fila principal. Lá ela fica guardada para alguém analisar o motivo e decidir: corrigir e reenviar, ou descartar.

**Q5. No Rota Vital, qual a diferença entre o hospital chamar a emissão de guia diretamente (síncrono) e passar por uma fila (assíncrono)? O que se ganha e o que se perde?**

No síncrono, o hospital chama a API e espera a guia na resposta. É simples e o hospital sabe na hora se deu certo, mas fica preso ao serviço de emissão. Se ele estiver lento ou fora do ar, o pedido falha, e um pico de pedidos num plantão bate direto no serviço.

Com a fila, o hospital só publica o pedido e recebe um "recebido". A emissão acontece quando um consumidor pegar a mensagem. Ganha-se:

- desacoplamento: o pedido não se perde se a emissão estiver fora;
- absorção de picos: a fila segura o excesso;
- escala: dá para colocar mais consumidores, como vimos com dois dividindo o trabalho;
- reentrega automática em caso de falha.

Perde-se a resposta imediata. O hospital precisa consultar o status ou ser avisado depois, e a guia pode não estar pronta na hora. Também ganhamos complexidade: consumidor idempotente, mensagens fora de ordem, DLQ para monitorar. Para a guia de transporte, que não precisa sair no mesmo segundo, a fila compensa. Para a reserva das bolsas, em que o hospital precisa saber na hora se há sangue compatível, o síncrono continua fazendo sentido.

## Evidências

| Arquivo | O que mostra |
|---|---|
| [00-versoes.txt](evidencias/00-versoes.txt) | versões de Docker, AWS CLI, Python e boto3 |
| [01-fila.txt](evidencias/01-fila.txt) | ElasticMQ no ar e fila `guias` criada com visibility timeout de 15 s |
| [02-produtor.txt](evidencias/02-produtor.txt) | produtor publicando as 21 mensagens |
| [02-um-consumidor.txt](evidencias/02-um-consumidor.txt) | um consumidor: 20 guias e a inválida voltando a cada 15 s |
| [03-consumidor-A.txt](evidencias/03-consumidor-A.txt) · [03-consumidor-B.txt](evidencias/03-consumidor-B.txt) | saída de cada um dos dois consumidores, com o PID |
| [03-produtor.txt](evidencias/03-produtor.txt) | produtor do experimento com dois consumidores |
| [03-resumo.txt](evidencias/03-resumo.txt) | contagem por consumidor e linha do tempo das guias |
| [04-dlq-filas.txt](evidencias/04-dlq-filas.txt) · [04-dlq-consumidor.txt](evidencias/04-dlq-consumidor.txt) | filas com DLQ e a inválida indo para a `guias-dlq` depois de 3 tentativas |

## Vídeo

Não gravei o vídeo. A fila no ar, os dois consumidores dividindo as mensagens e a mensagem inválida voltando estão registrados com as saídas completas em `evidencias/` e no log da execução do GitHub Actions.

## Uso de IA

Conforme a PO-CESAR-021.

- **Ferramenta:** Claude (Anthropic).
- **Finalidade:** apoio para adaptar o produtor e o consumidor do roteiro, escrever o script e o workflow que rodam os experimentos no GitHub Actions, montar o README e redigir as respostas.
- **Como validei:** os experimentos rodaram de verdade com o ElasticMQ no GitHub Actions, e as saídas estão em `evidencias/` e no log público da execução. Conferi nas saídas a divisão entre os consumidores, a ordem das guias, os horários da mensagem inválida (15 s entre as tentativas) e a ida para a DLQ. Também revisei as respostas com o conteúdo das Aulas 006 e 007 e com a documentação do SQS sobre visibility timeout, filas padrão e DLQ.
