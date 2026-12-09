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
| `validacao/cenarios_aceite_migration_016.sql` | Cenários da 016 (recebimento de fiado na `vw_caixa_resumo`). Exige a 012 aplicada; confere que os números atuais da view não mudam, **aplica a migration 016 duas vezes** (idempotência e schema da view) e roda as regras numa transação com `ROLLBACK`. Se a base já tiver evento que não é `VENDA` com caixa e pagamento (contagem na base inteira, ex.: `RECEBIMENTO` de fiado lançado pelo sistema), a 016 muda esses números de propósito: os cenários "Dados: nenhum evento não VENDA..." e "Dados atuais: colunas antigas..." saem como `PASS (N/A: base já tem RECEBIMENTO em caixa; validado em base limpa)`. Em seed limpo eles valem normalmente. Não usa "016 já aplicada" como atalho: o script reaplica a 011/012 antes deste cenário e a view volta sem as colunas da 016. Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_017.sql` | Cenários da 017 (índices do histórico de estoque e do extrato do cliente, autor e motivo em perda/amostra/ajuste de estoque, `CHECK`s do combo). Exige a 012 aplicada; mostra a contagem de violações, **aplica a migration 017 duas vezes** e roda as regras numa transação com `ROLLBACK`. Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_018.sql` | Cenários da 018 (promoção: vigência, produto e categoria, `CHECK`s da promoção e do item; vendas antigas, `vw_caixa_resumo` e totais iguais, limitados aos eventos e caixas que existiam no início do arquivo). **Aplica a migration 018 duas vezes** e roda as regras numa transação com `ROLLBACK`. Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_019.sql` | Cenários da 019 (composição do combo na venda). Exige a 017 aplicada; **aplica a migration 019 duas vezes** e roda as regras numa transação com `ROLLBACK`. Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_022.sql` | Cenários da 022 (ml por ingrediente na composição). Exige a 017 e a 019 aplicadas; **aplica a migration 022 duas vezes** e roda as regras numa transação com `ROLLBACK`: linha em ml válida passa; ml 0, negativo ou com quantidade 2 é recusado; linha em unidades continua passando; existentes ficam com `quantidade_ml` NULL na 1ª aplicação (se a 022 já estava aplicada, confere que reaplicar não altera `quantidade_ml`). Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_migration_023.sql` | Cenários da 023 (`custo_total` em `movimento_estoque` e `movimento_volume`). Exige a 015 e a 017 aplicadas; **aplica a migration 023 duas vezes** e roda as regras numa transação com `ROLLBACK`: a coluna aceita NULL, 0 e valor positivo e recusa negativo; existentes ficam NULL na 1ª aplicação. Não recria o banco: para provar que banco do zero e migrations em sequência dão o mesmo resultado, rode este arquivo no banco migrado e num banco recriado pelo `script_create_database.sql` (os cenários "Schema" conferem a mesma definição nos dois). Mesmo comando, trocando o nome do arquivo. |
| `validacao/cenarios_aceite_seed_demo.sql` | Conferência dos dados de demonstração (seção 10 do script): pagamentos x total, livros de estoque e volume x saldo final, saldo devedor x extrato, caixas x `vw_caixa_resumo`, hoje vazio, reposição e contagens. Só leitura; rode no dia em que o banco foi criado. Mesmo comando, trocando o nome do arquivo. |
| `scripts/aplicar-migrations.ps1` | Windows/PowerShell: backup + migrations 011 a 023 + cenários de aceite. Ver "Aplicar as migrations 011 a 023 com o script". |
| `.gitignore` | Ignora `backup-*.sql` e `*.bak` (backups contêm dados do banco e **nunca** são versionados). |

## Banco novo

Execute o `script_create_database.sql` inteiro.

**Perfis do seed:** `admin` é administrador, com as 21 permissões. `caixa_lucas` é vendedor, com `produtos_ver`,
`estoque_ver`, `vendas_registrar`, `vendas_historico` e `caixa_abrir_fechar`. `barman_igor` é barman, com
`produtos_ver`, `estoque_ver`, `estoque_entrada`, `estoque_perdas`, `estoque_historico` e `vendas_registrar`
(a seção 2 do script concede todas e a seção 10 retira as que não são de barman).

**Dados de demonstração:** a seção 10 do script cria 6 dias de histórico (D-6 a D-1): um caixa fechado por dia
(`caixa_lucas`, com sangrias, suprimentos e diferenças de contagem), 45 vendas de todos os produtos com
pagamentos (inclusive divididos e fiado), descontos, 1 cancelamento, 1 devolução parcial, recebimentos de fiado,
entradas, perdas e amostra, livros de estoque e de volume encadeados com o estoque final, custos dos produtos, os
clientes Rafael Mendes e Juninho e a promoção ativa `Heineken 10% off`. As datas são relativas ao dia em que o
script roda, e **hoje fica vazio** (nenhuma venda e nenhum caixa aberto), para abrir o caixa ao vivo. Para
conferir, no mesmo dia da criação, rode `validacao/cenarios_aceite_seed_demo.sql` (só leitura; todas as linhas
devem mostrar `PASS`).

**Banco antigo na sua máquina:** para ficar com esse seed, execute o novo `script_create_database.sql`. Ele
**APAGA todos os dados** do banco `adega_underground` (`DROP DATABASE`): faça backup antes se precisar deles.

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
11. A `016` recria a `vw_caixa_resumo` para o pagamento de fiado (evento `tbl_evento` tipo `RECEBIMENTO` com
    `evento_pagamento`): `recebimentos_dinheiro`, `recebimentos_eletronicos` e `recebimentos_eletronicos_cancelados`
    passam a contar só `VENDA`; colunas novas no fim `recebimentos_fiado_dinheiro` (entra no esperado) e
    `recebimentos_fiado_eletronicos` (informativa), ambas sem recebimentos cancelados. As demais colunas mantêm
    nome e posição. Sem evento que não seja `VENDA` com caixa e pagamento, nenhum número muda; confira antes:
    `SELECT COUNT(*) FROM tbl_evento e JOIN evento_pagamento ep ON ep.id_evento = e.id_evento WHERE e.id_caixa IS NOT NULL AND e.tipo <> 'VENDA';`
    Estorno de recebimento = marcar o evento `CANCELADA` (sai do esperado sozinho); não lançar `DEVOLUCAO_DINHEIRO`.
12. A `017` cria índices `movimento_estoque (criado_em)`, `movimento_estoque (id_funcionario, criado_em)` e
    `tbl_evento (tbl_cliente_id_cliente, data_hora_evento)`, e `CHECK`s: `PERDA`, `AMOSTRA` e `AJUSTE` em
    `movimento_estoque` exigem `id_funcionario` e `motivo` não vazio; `tbl_combo.quantidade_produto > 0`; combo não
    é componente de si mesmo. Cada `CHECK` só entra se nenhuma linha violar (senão, linha `AVISO`); as consultas de
    conferência estão no cabeçalho da migration. O back-end atual não grava esses tipos nem cadastra combo.
13. A `018` cria a tabela `promocao` (alvo `PRODUTO` ou `CATEGORIA`, `tipo_beneficio` `PERCENTUAL` ou `VALOR`,
    vigência `[inicio_vigencia, fim_vigencia)`, `ativo`, criador) e, em `item_evento`, `preco_cheio` (NULL),
    `desconto_promocao` (desconto da linha em R$, DEFAULT 0) e `id_promocao` (FK opcional), com `CHECK`s de coerência:
    `subtotal_item = quantidade x preco_unitario` e `desconto_promocao = quantidade x (preco_cheio - preco_unitario)`.
    Linhas antigas ficam com `preco_cheio` NULL (sem promoção); nenhum dado é reescrito. O `CHECK` do subtotal só
    entra se nenhuma linha violar; confira antes:
    `SELECT COUNT(*) FROM item_evento WHERE preco_unitario IS NOT NULL AND subtotal_item IS NOT NULL AND subtotal_item <> quantidade * preco_unitario;`
    `tbl_evento.subtotal` = soma dos `subtotal_item` (já promocionais) e `total = subtotal - desconto manual`, como hoje.
14. A `019` cria `evento_combo_item` (composição do combo gravada na venda: componente, quantidade por combo e
    total; FK composta para `item_evento`). Tabela nova, sem backfill: vendas antigas de combo ficam sem linhas.
15. A `021` só corrige dados: `UPDATE tbl_produto SET imagem = NULL WHERE imagem = 'amstel_latao.png'` (imagem do
    seed que não é URL e é rejeitada pelo front). O `script_create_database.sql` já insere NULL. Re-executável: na
    segunda vez não altera nenhuma linha.
16. A `022` cria `quantidade_ml` (INT NULL) em `tbl_combo` e em `evento_combo_item`, com os `CHECK`s `chk_combo_ml` e
    `chk_evento_combo_item_ml`: linha em ml = 1 porção de `quantidade_ml` ml (quantidade 1); ml total na venda =
    `quantidade_ml x quantidade_total`. Linha em unidades fica com NULL. Sem backfill: dados existentes ficam NULL.
17. A `023` cria `custo_total` (DECIMAL(12,2) NULL) em `movimento_estoque` e em `movimento_volume`, com os `CHECK`s
    `chk_movimento_estoque_custo` e `chk_movimento_volume_custo` (NULL ou >= 0). É o valor em R$ do que saiu, congelado
    no movimento, só em `PERDA` e `AMOSTRA` (NULL = sem custo confiável e nos outros tipos; regra do serviço). Sem
    backfill. O índice `(tipo, criado_em)` das duas tabelas já existe desde a 015.

## Aplicar as migrations 011 a 023 com o script (Windows)

`scripts/aplicar-migrations.ps1` faz, nesta ordem: backup do banco, aplicação das migrations 011 a 023, e
execução dos cenários de aceite de `validacao/` que existirem (`step0`, `caixa_passo2`, `devolucao_parcial`,
`migration_015` a `migration_019`, `migration_022` e `migration_023`). Para a 003 a 010, siga os passos de "Banco já existente" acima.

**Quando rodar:** no banco de **desenvolvimento**, depois de baixar migrations novas, ou para reaplicar e
conferir tudo (as migrations são idempotentes). Não use em produção: os cenários aplicam de novo a 011, a
012, da 015 à 019, a 022 e a 023 e inserem dados de teste (desfeitos com `ROLLBACK`). Se a 015, a 017 ou a 018 mostrar uma linha
`AVISO`, há dados que violam o `CHECK` novo: ele não é criado e o cenário correspondente sai como `FALHA`.
**Ordem da view:** a 011, a 012 e a 016 recriam a `vw_caixa_resumo`. Os cenários do passo 2 e da devolução parcial
reaplicam a 011/012 e voltam a view à versão antiga por alguns instantes; o cenário da 016 roda depois e a deixa na
versão final. Se rodar um cenário antigo sozinho, execute a `016` de novo em seguida.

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
| `movimento_estoque` | razão do estoque em unidades, com saldo anterior e posterior (perda, amostra e ajuste com autor e motivo obrigatórios) |
| `devolucao`, `devolucao_item` | devolução parcial: venda, caixa, forma de reembolso, motivo e itens (volta ou não ao estoque) |
| `promocao` | promoção por produto ou categoria, com vigência e tipo de benefício; aplicada no item (`item_evento.preco_cheio`, `desconto_promocao`, `id_promocao`) |
| `evento_combo_item` | composição do combo gravada na venda (componente, quantidade por combo e total) |
| `vw_caixa_resumo` (view) | esperado = fundo + vendas em dinheiro + fiado recebido em dinheiro + entradas - sangrias - devoluções (líquidos de troco) |

## Tabelas dos microsserviços

| Tabela | Serviço | Finalidade |
|---|---|---|
| `daily_report_processed` | daily-report-service | 1 relatório por dia |
| `notification_stock_alert_sent` | notification-service | 1 alerta por produto por dia + trava contra envio duplicado |