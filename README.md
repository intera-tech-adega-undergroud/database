# database

Scripts do banco MySQL `adega_underground`, compartilhado pelo back-end e pelos microsserviços.

## Arquivos

| Arquivo | Uso |
|---|---|
| `script_create_database.sql` | Recria o banco **do zero**, com dados de exemplo. Começa com `DROP DATABASE`: **apaga tudo**. |
| `modelagem_database_adega_underground.mwb` | Modelagem no MySQL Workbench. |
| `validacao/diagnostico_pre_migracao.sql` | Só `SELECT`. Rode **antes** das migrations num banco com dados reais: lista duplicados, ml inválido, doses sem pai etc. |
| `validacao/cenarios_aceite_step0.sql` | Cenários de aceite (pagamento dividido, caixa, preço, ml...). Roda numa transação com `ROLLBACK`; todas as linhas devem mostrar `PASS`. |
| `validacao/cenarios_aceite_caixa_passo2.sql` | Cenários do passo 2 do caixa (sangria, entrada, devolução, cancelamento, dose). **Aplica a migration 011 duas vezes** (teste de idempotência) e depois roda as regras numa transação com `ROLLBACK`. Execute da raiz do repositório: `mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_caixa_passo2.sql"`. |
| `validacao/cenarios_aceite_devolucao_parcial.sql` | Cenários da devolução parcial. Exige a 011 aplicada; **aplica a migration 012 duas vezes** (idempotência) e roda as regras numa transação com `ROLLBACK`. Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_015.sql` | Cenários da 015 (índices de perdas e da garrafa aberta, autor e motivo obrigatórios em perda, amostra e ajuste). Exige a 011 aplicada; **aplica a migration 015 duas vezes** (idempotência) e roda as regras numa transação com `ROLLBACK`. Mesmo comando, trocando o nome do arquivo. |
| `scripts/aplicar-migrations.ps1` | Windows/PowerShell: backup + migrations 011 a 015 + cenários de aceite. Ver "Aplicar as migrations 011 a 015 com o script". |
| `.gitignore` | Ignora `backup-*.sql` e `*.bak` (backups contêm dados do banco e **nunca** são versionados). |

## Banco novo

Execute o `script_create_database.sql` inteiro.

Pelo terminal, use sempre `mysql --default-character-set=utf8mb4 -u root -p < arquivo.sql`
(sem isso os acentos podem ser gravados errado). Os scripts já começam com `SET NAMES utf8mb4`.

## Banco já existente

1. Faça backup e rode `validacao/diagnostico_pre_migracao.sql`; corrija o que ele listar.
2. Execute, em ordem numérica, os scripts de `migrations/` que ainda não foram aplicados.
   Eles podem ser executados mais de uma vez sem erro.
3. A `008_triggers_historico_preco.sql` exige privilégio de trigger; com log binário ligado (ex.: RDS) pode
   falhar com erro 1419. Nesse caso não a execute: o histórico de preços passa a ser gravado pela aplicação.
4. A `005_backfill_valores_vendas.sql` deve ser executada de novo imediatamente antes de publicar o Step 2
   (vendas feitas pelo back-end antigo depois da 004 entram sem valor).
5. As migrations 003 a 010 só adicionam colunas com `NULL`/`DEFAULT` e novas tabelas: o back-end atual
   continua funcionando sem alteração de código.
6. A `011` só acrescenta `CHECK`s, um valor de enum e uma coluna na view. O back-end atual não cancela vendas
   nem grava `movimento_caixa`, então continua funcionando; o código do passo 2 precisa respeitar as novas regras.
7. A `012` só cria tabelas, uma coluna `NULL`, um valor de enum e uma coluna na view: o back-end atual continua
   funcionando. Duas regras da devolução ficam no serviço (o MySQL não tem `CHECK` entre tabelas): quantidade
   devolvida <= vendida e soma dos itens = `valor_total`. As consultas de conferência estão no cenário da 012.
8. A `013` só cria dois índices em `caixa` (listagem paginada por status, período de abertura e responsável).
   Não muda colunas nem dados.
9. A `014` só cria um índice em `devolucao` (dashboard: devoluções por período). Não muda colunas nem dados.
10. A `015` cria índices `(tipo, criado_em)` em `movimento_volume` e `movimento_estoque` (perdas, amostras e
    ajustes por período) e `(id_produto, status)` em `tbl_unidade_bebida` (garrafa aberta por produto), e um
    `CHECK`: `PERDA`, `AMOSTRA` e `AJUSTE` em `movimento_volume` exigem `id_funcionario` e `motivo` não vazio.
    Se alguma linha atual violar a regra, o `CHECK` não é criado e aparece uma linha `AVISO`. Antes, confira:
    `SELECT COUNT(*) FROM movimento_volume WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE') AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0);`
    O back-end atual não grava `movimento_volume`, então continua funcionando.

## Aplicar as migrations 011 a 015 com o script (Windows)

`scripts/aplicar-migrations.ps1` faz, nesta ordem: backup do banco, aplicação das migrations 011, 012, 013,
014 e 015, e execução dos cenários de aceite de `validacao/` que existirem (`step0`, `caixa_passo2`,
`devolucao_parcial`, `migration_015`). Para a 003 a 010, siga os passos de "Banco já existente" acima.

**Quando rodar:** no banco de **desenvolvimento**, depois de baixar migrations novas, ou para reaplicar e
conferir tudo (as migrations são idempotentes). Não use em produção: os cenários aplicam de novo a 011, a
012 e a 015 e inserem dados de teste (desfeitos com `ROLLBACK`). Se a 015 mostrar uma linha `AVISO`, há
perda, amostra ou ajuste sem autor ou motivo no banco: o `CHECK` não é criado e o cenário da 015 sai como `FALHA`.

**Como rodar** (PowerShell, na raiz do repositório):

```powershell
# Política de execução: libera scripts só nesta janela do PowerShell (não muda a configuração da máquina).
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
# Se o arquivo veio de download/zip e o Windows o bloqueou:
Unblock-File .\scripts\aplicar-migrations.ps1

.\scripts\aplicar-migrations.ps1
# mysql/mysqldump fora do PATH: informe a pasta bin do MySQL
.\scripts\aplicar-migrations.ps1 -MysqlBin "C:\Program Files\MySQL\MySQL Server 8.4\bin"
# outro usuário, ou só aplicar sem os cenários
.\scripts\aplicar-migrations.ps1 -Usuario dev -SemCenarios
```

- **Senha:** pedida no terminal; fica só na variável `MYSQL_PWD` durante a execução e é apagada no fim.
- **Backup:** antes de qualquer alteração o script grava `backup-adega_underground-<data-hora>.sql` na raiz
  do repositório (com rotinas e triggers). Se o backup falhar, nada é alterado. O arquivo está no
  `.gitignore`: guarde-o fora do repositório se precisar mantê-lo. Para restaurar:
  `cmd /c "mysql --default-character-set=utf8mb4 -u root -p adega_underground < backup-adega_underground-<data-hora>.sql"`.
- **Resultado:** para cada arquivo de cenários aparece `OK` ou `FALHA` (com as linhas `FAIL`). A conferência
  usa o código de saída do `mysql`, a palavra `PASSARAM` e a ausência de `FAIL`, então não depende da acentuação
  do terminal. O script termina com código 0 (tudo certo) ou 1 (algum cenário falhou; as migrations já foram
  aplicadas e o backup continua disponível).

## Convenção das migrations

- Nome: `NNN_descricao_em_snake_case.sql` (ex.: `001_create_notification_stock_alert_sent.sql`).
- Toda tabela nova entra no script principal **e** em uma migration.
- Uma migration já commitada nunca é editada; correções viram um novo número.
- Idempotência de `ALTER TABLE`: o MySQL não tem `ADD COLUMN IF NOT EXISTS`; as migrations 003+ criam
  procedures auxiliares (`adega_mig_*`) no início e as removem no fim. Constraints (`CHECK`, `UNIQUE`) que
  podem colidir com dados existentes só são criadas se nenhuma linha as violar; senão a migration mostra
  uma linha `AVISO` e segue. Corrija os dados e execute de novo.

## Tabelas do monólito acrescentadas no Step 0

| Tabela | Finalidade |
|---|---|
| `dmsao_forma_pagamento` | formas de pagamento normalizadas (`eh_dinheiro`, `gera_saldo_devedor`) |
| `evento_pagamento` | N pagamentos por evento: valor recebido, valor aplicado e troco |
| `caixa`, `movimento_caixa` | abertura/fechamento e movimentações (entrada adicional, sangria, devolução) |
| `historico_preco_produto` | preço anterior e novo, usuário, data e origem (trigger da `008`) |
| `movimento_volume` | ml por garrafa: abertura, venda, amostra, perda, ajuste, cancelamento de dose (perda, amostra e ajuste com autor e motivo obrigatórios) |
| `movimento_estoque` | razão do estoque em unidades, com saldo anterior e posterior |
| `devolucao`, `devolucao_item` | devolução parcial: venda, caixa, forma de reembolso, motivo e itens (volta ou não ao estoque) |
| `vw_caixa_resumo` (view) | esperado = fundo + dinheiro líquido + entradas - sangrias - devoluções |

## Tabelas dos microsserviços

| Tabela | Serviço | Finalidade |
|---|---|---|
| `daily_report_processed` | daily-report-service | 1 relatório por dia |
| `notification_stock_alert_sent` | notification-service | 1 alerta por produto por dia + trava contra envio duplicado |