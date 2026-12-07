# ANDAMENTO — repositório database

## Tarefa 1 — Análise de schema: passo 2 do caixa e cancelamento de venda (2026-12-04)

**Status:** concluída. D-A = 1, D-B = 1, D-C = 1 aprovadas em 2026-12-04; a migration foi criada na Tarefa 2.
A pergunta L6 foi respondida (devolução total **e** parcial) e virou a decisão D-D, na Tarefa 2.

Escopo analisado: sangria, entrada adicional, devolução em dinheiro e cancelamento de venda, comparando a
`006_caixa.sql` (e 004/009) com o código atual do monólito (`Caixa`, `CaixaService`, `Evento`,
`MovimentoEstoque`, `TipoMovimentoVolume`, `EventoService`).

### 1. O que já está coberto (não precisa de schema)

| Necessidade | Onde já existe |
|---|---|
| Registrar sangria, entrada adicional, devolução (tipo, valor > 0, motivo, quem, quando) | `movimento_caixa` (006) |
| Vincular devolução à venda | `movimento_caixa.id_evento` (FK; o InnoDB já cria índice para a FK) |
| Esperado do caixa considerando as movimentações | `vw_caixa_resumo` (006) |
| Marcar venda cancelada, quando, por quem e motivo | `tbl_evento.status`, `cancelado_em`, `id_funcionario_cancelamento`, `motivo_cancelamento` (004) |
| Devolver itens ao estoque | `movimento_estoque.tipo = 'CANCELAMENTO'` (009) |
| Desfazer fiado da venda cancelada | `tbl_cliente.saldo_devedor` (o serviço abate; sem coluna nova) |

Regras que ficam **no serviço** (o banco não consegue ou não deve impor):
- movimentação só em caixa `ABERTO`: usar a mesma trava compartilhada da venda (`findParaVenda`), para o
  fechamento esperar movimentações em andamento;
- sangria não maior que o dinheiro em caixa; devolução não maior que o dinheiro recebido na venda;
- cancelamento duplo: `SELECT ... FOR UPDATE` no `tbl_evento` antes de mudar o status;
- devolução de venda de caixa já fechado entra no caixa aberto **atual** do operador (o schema já permite:
  `movimento_caixa.id_caixa` e `id_evento` são independentes).

### 2. Lacunas encontradas

| # | Lacuna | Precisa de decisão? |
|---|---|---|
| L1 | `chk_evento_cancelamento` só exige `cancelado_em`. Venda cancelada pode ficar sem autor e sem motivo; venda concluída pode ter dados de cancelamento. | Não (endurecimento) |
| L2 | `movimento_caixa.motivo` é `NOT NULL`, mas aceita texto vazio. | Não (endurecimento) |
| L3 | Nada liga o tipo ao vínculo com a venda: `DEVOLUCAO_DINHEIRO` pode ficar sem `id_evento`, e sangria/entrada podem ter `id_evento`. | **D-A** |
| L4 | Cancelar venda de **dose**: `movimento_volume` não tem tipo para devolver ml e o `CHECK` de sentido só aceita `ml_delta > 0` em `AJUSTE`. | **D-B** |
| L5 | `vw_caixa_resumo.recebimentos_eletronicos` continua somando Pix/cartão de vendas canceladas (não afeta o esperado em dinheiro, só o resumo). | **D-C** |
| L6 | Devolução **parcial** (devolver 1 item sem cancelar a venda) não tem suporte: `item_evento` não guarda quantidade devolvida e `tbl_evento.status` só tem `CONCLUIDA`/`CANCELADA`. | **Pergunta** (fora da proposta) |

Observação de código (não é schema): `Evento.java` não mapeia `id_funcionario_cancelamento`. Com o `CHECK`
da L1, o back-end precisa mapear essa coluna antes de implementar o cancelamento. O back-end atual não cancela
vendas, então a L1 não quebra nada hoje.

### 3. Decisões pendentes

**D-A — devolução em dinheiro sempre ligada a uma venda?**
1. Obrigatória (`DEVOLUCAO_DINHEIRO` ⇔ `id_evento` preenchido). Rastreável; impede devolução "avulsa".
   Obriga atualizar `validacao/cenarios_aceite_step0.sql` (insere devolução sem venda).
2. Opcional (como hoje). Flexível, mas a devolução pode ficar sem origem no histórico.
- Recomendação: **1**. Devolução sem venda é, na prática, uma sangria com outro nome.

**D-B — o que acontece com o ml de uma dose cancelada?**
1. Novo tipo `CANCELAMENTO` em `movimento_volume`, com `ml_delta > 0` e `id_evento` obrigatório. Semântica
   clara; exige `CANCELAMENTO` no enum Java `TipoMovimentoVolume`.
2. Usar `AJUSTE` com motivo. Sem schema; o histórico perde a distinção entre ajuste e cancelamento.
3. Não devolver ml (dose servida vira perda). Sem schema; errado quando o cancelamento é erro de digitação.
- Recomendação: **1**.

**D-C — Pix/cartão de venda cancelada no resumo do caixa**
1. Nova coluna `recebimentos_eletronicos_cancelados` na view (a coluna atual não muda de significado).
   Compatível com `CaixaRepository.calcularValorEsperado`, que lê só `valor_esperado_calculado`.
2. Novo tipo `ESTORNO_ELETRONICO` em `movimento_caixa`. Mistura dinheiro físico com eletrônico na tabela do caixa.
3. Nada no banco; quem consulta filtra por `status`.
- Recomendação: **1**.

**Pergunta L6:** a "devolução em dinheiro" do passo 2 é só o estorno de uma venda cancelada inteira, ou também
cobre devolver parte dos itens? Se cobrir, precisa de uma proposta à parte (colunas em `item_evento` e talvez
status `PARCIALMENTE_DEVOLVIDA`).

### 4. Script proposto (NÃO criado): `migrations/011_caixa_movimentos_e_cancelamento.sql`

Assume D-A = 1, D-B = 1, D-C = 1. Depois de aprovado, as mesmas regras entram no `script_create_database.sql`
(tabelas `tbl_evento`, `movimento_caixa`, `movimento_volume` e view `vw_caixa_resumo`).

```sql
-- 011. Caixa: movimentações e cancelamento de venda || Monólito (back-end)  [passo 2 do caixa]
-- - tbl_evento: venda cancelada exige data, autor e motivo; venda concluída não tem dados de cancelamento.
-- - movimento_caixa: motivo não vazio; DEVOLUCAO_DINHEIRO sempre ligada a uma venda (e só ela).
-- - movimento_volume: tipo CANCELAMENTO devolve ml de dose cancelada (ml_delta > 0, com venda).
-- - vw_caixa_resumo: nova coluna recebimentos_eletronicos_cancelados (fórmula do esperado não muda).
-- CHECKs que podem colidir com dados existentes só entram se nenhuma linha violar (senão mostra AVISO).
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

DELIMITER $$

DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
CREATE PROCEDURE adega_mig_add_check_if_clean(IN p_table VARCHAR(64), IN p_name VARCHAR(64),
                                              IN p_expr TEXT, IN p_violation TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND CONSTRAINT_NAME = p_name) THEN
        SET @adega_sql = CONCAT('SELECT COUNT(*) INTO @adega_violacoes FROM `', p_table, '` WHERE ', p_violation);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
        IF @adega_violacoes = 0 THEN
            SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD CONSTRAINT `', p_name, '` CHECK (', p_expr, ')');
            PREPARE adega_stmt FROM @adega_sql;
            EXECUTE adega_stmt;
            DEALLOCATE PREPARE adega_stmt;
        ELSE
            SELECT CONCAT('AVISO: constraint ', p_name, ' NAO criada; ', @adega_violacoes,
                          ' linha(s) de ', p_table, ' violam a regra. Corrija e execute de novo.') AS aviso;
        END IF;
    END IF;
END$$

-- Acrescenta um valor a uma coluna ENUM se ele ainda não estiver no tipo.
DROP PROCEDURE IF EXISTS adega_mig_add_enum_value$$
CREATE PROCEDURE adega_mig_add_enum_value(IN p_table VARCHAR(64), IN p_column VARCHAR(64),
                                          IN p_value VARCHAR(64), IN p_definition TEXT)
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND COLUMN_NAME = p_column
                 AND COLUMN_TYPE NOT LIKE CONCAT('%''', p_value, '''%')) THEN
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` MODIFY COLUMN `', p_column, '` ', p_definition);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

-- Troca um CHECK pelo novo texto, mantendo o nome, se o atual ainda não contém p_marker.
DROP PROCEDURE IF EXISTS adega_mig_replace_check$$
CREATE PROCEDURE adega_mig_replace_check(IN p_table VARCHAR(64), IN p_name VARCHAR(64),
                                         IN p_marker VARCHAR(64), IN p_expr TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.CHECK_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_NAME = p_name
                     AND CHECK_CLAUSE LIKE CONCAT('%', p_marker, '%')) THEN
        IF EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND CONSTRAINT_NAME = p_name) THEN
            SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` DROP CHECK `', p_name, '`');
            PREPARE adega_stmt FROM @adega_sql;
            EXECUTE adega_stmt;
            DEALLOCATE PREPARE adega_stmt;
        END IF;
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD CONSTRAINT `', p_name, '` CHECK (', p_expr, ')');
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

DELIMITER ;


-- L1: cancelamento completo e coerente.
CALL adega_mig_add_check_if_clean('tbl_evento', 'chk_evento_cancelamento_completo',
    '(status = ''CONCLUIDA'' AND cancelado_em IS NULL AND id_funcionario_cancelamento IS NULL
          AND motivo_cancelamento IS NULL)
     OR (status = ''CANCELADA'' AND cancelado_em IS NOT NULL AND id_funcionario_cancelamento IS NOT NULL
          AND CHAR_LENGTH(TRIM(COALESCE(motivo_cancelamento, ''''))) > 0)',
    'NOT ((status = ''CONCLUIDA'' AND cancelado_em IS NULL AND id_funcionario_cancelamento IS NULL
               AND motivo_cancelamento IS NULL)
          OR (status = ''CANCELADA'' AND cancelado_em IS NOT NULL AND id_funcionario_cancelamento IS NOT NULL
               AND CHAR_LENGTH(TRIM(COALESCE(motivo_cancelamento, ''''))) > 0))');

-- L2: motivo da movimentação não pode ser vazio.
CALL adega_mig_add_check_if_clean('movimento_caixa', 'chk_movimento_caixa_motivo',
    'CHAR_LENGTH(TRIM(motivo)) > 0',
    'CHAR_LENGTH(TRIM(motivo)) = 0');

-- L3 / D-A: devolução em dinheiro sempre tem venda; sangria e entrada nunca têm.
CALL adega_mig_add_check_if_clean('movimento_caixa', 'chk_movimento_caixa_evento',
    '(tipo = ''DEVOLUCAO_DINHEIRO'') = (id_evento IS NOT NULL)',
    '(tipo = ''DEVOLUCAO_DINHEIRO'') <> (id_evento IS NOT NULL)');

-- L4 / D-B: ml de dose cancelada volta para a garrafa.
CALL adega_mig_add_enum_value('movimento_volume', 'tipo', 'CANCELAMENTO',
    'ENUM(''ABERTURA'',''VENDA'',''AMOSTRA'',''PERDA'',''AJUSTE'',''CANCELAMENTO'') NOT NULL');
CALL adega_mig_replace_check('movimento_volume', 'chk_movimento_volume_sentido', 'CANCELAMENTO',
    '(tipo IN (''VENDA'',''AMOSTRA'',''PERDA'') AND ml_delta < 0)
     OR (tipo = ''ABERTURA'' AND ml_delta = 0)
     OR (tipo = ''CANCELAMENTO'' AND ml_delta > 0 AND id_evento IS NOT NULL)
     OR tipo = ''AJUSTE''');

-- L5 / D-C: eletrônico de venda cancelada separado no resumo (coluna nova no fim; o resto não muda).
CREATE OR REPLACE VIEW vw_caixa_resumo AS
SELECT t.*,
       t.valor_contado - t.valor_esperado_calculado AS diferenca_calculada
FROM (
    SELECT c.id_caixa,
           c.id_funcionario_responsavel,
           c.status,
           c.aberto_em,
           c.fechado_em,
           c.fundo_inicial,
           COALESCE(r.dinheiro, 0)   AS recebimentos_dinheiro,
           COALESCE(r.eletronico, 0) AS recebimentos_eletronicos,
           COALESCE(m.entradas, 0)   AS entradas_adicionais,
           COALESCE(m.sangrias, 0)   AS sangrias,
           COALESCE(m.devolucoes, 0) AS devolucoes_dinheiro,
           c.fundo_inicial + COALESCE(r.dinheiro, 0) + COALESCE(m.entradas, 0)
               - COALESCE(m.sangrias, 0) - COALESCE(m.devolucoes, 0) AS valor_esperado_calculado,
           c.valor_contado,
           COALESCE(r.eletronico_cancelado, 0) AS recebimentos_eletronicos_cancelados
    FROM caixa c
    LEFT JOIN (
        SELECT e.id_caixa,
               SUM(IF(f.eh_dinheiro = 1, ep.valor_aplicado, 0)) AS dinheiro,
               SUM(IF(f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0, ep.valor_aplicado, 0)) AS eletronico,
               SUM(IF(f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0 AND e.status = 'CANCELADA',
                      ep.valor_aplicado, 0)) AS eletronico_cancelado
        FROM tbl_evento e
        JOIN evento_pagamento ep ON ep.id_evento = e.id_evento
        JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = ep.id_forma_pagamento
        WHERE e.id_caixa IS NOT NULL
        GROUP BY e.id_caixa
    ) r ON r.id_caixa = c.id_caixa
    LEFT JOIN (
        SELECT id_caixa,
               SUM(IF(tipo = 'ENTRADA_ADICIONAL', valor, 0)) AS entradas,
               SUM(IF(tipo = 'SANGRIA', valor, 0)) AS sangrias,
               SUM(IF(tipo = 'DEVOLUCAO_DINHEIRO', valor, 0)) AS devolucoes
        FROM movimento_caixa
        GROUP BY id_caixa
    ) m ON m.id_caixa = c.id_caixa
) t;


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DROP PROCEDURE IF EXISTS adega_mig_add_enum_value$$
DROP PROCEDURE IF EXISTS adega_mig_replace_check$$
DELIMITER ;
```

### 5. Impacto fora deste repositório (para os steps de código)

- `Evento.java`: mapear `id_funcionario_cancelamento` (necessário por causa da L1).
- `TipoMovimentoVolume`: acrescentar `CANCELAMENTO` (D-B).
- `validacao/cenarios_aceite_step0.sql`: a devolução sem `id_evento` (linha 84) passa a ser rejeitada (D-A);
  ajustar o cenário ou criar `cenarios_aceite_caixa_passo2.sql`.

### 6. Próximos passos

1. Aprovar ou ajustar D-A, D-B, D-C e responder a pergunta L6.
2. Criar `migrations/011_...sql` e refletir no `script_create_database.sql`.
3. Testar num banco local: rodar a 011 duas vezes (idempotência) e os cenários de aceite.

---

## Tarefa 2 — Migration 011, cenários de aceite e opções da devolução parcial (2026-12-04)

**Status:** concluída (commit `f6a13fd`). D-D decidida: opção 2, implementada na Tarefa 3.
Nenhum SQL foi executado no banco: quem aplica é o desenvolvedor.

### O que foi feito

| Arquivo | Alteração |
|---|---|
| `migrations/011_caixa_movimentos_e_cancelamento.sql` | **novo**: L1, L2, L3 (D-A), L4 (D-B), L5 (D-C), como na proposta da Tarefa 1 |
| `script_create_database.sql` | mesmas regras: `chk_evento_cancelamento_completo` (seção 5); `chk_movimento_caixa_motivo` e `chk_movimento_caixa_evento` (seção 17); `CANCELAMENTO` no enum e no `chk_movimento_volume_sentido` (seção 19); coluna `recebimentos_eletronicos_cancelados` na view (seção 21) |
| `validacao/cenarios_aceite_step0.sql` | a devolução de R$ 5 agora aponta para a venda 2 (`id_evento = @v2`); o resultado esperado (131,00) não muda. Funciona com e sem a 011 |
| `validacao/cenarios_aceite_caixa_passo2.sql` | **novo**: parte 1 aplica a 011 **duas vezes** e compara uma assinatura do schema (CHECKs, enum, colunas da view) entre as execuções; parte 2 testa as regras numa transação com `ROLLBACK` (28 cenários no total) |
| `CLAUDE.md`, `README.md` | linha da 011 na tabela de migrations; novo arquivo de validação e como executá-lo |

### Como executar (PowerShell, na raiz do repositório `database`)

1. Faça backup do banco. O arquivo do passo 2 **aplica a 011** (DDL não tem rollback).
2. `mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_caixa_passo2.sql"`
3. `mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_step0.sql"`. Nos dois, a última linha deve ser `TODOS OS CENÁRIOS PASSARAM`.

(O PowerShell não aceita `< arquivo.sql`; por isso o `-e "source ..."`.)

### Impacto no back-end (para o step de código do passo 2)

- `Evento.java`: mapear `id_funcionario_cancelamento` (sem isso, o cancelamento é rejeitado pelo `CHECK`).
- `TipoMovimentoVolume`: acrescentar `CANCELAMENTO`.
- Gravar `DEVOLUCAO_DINHEIRO` sempre com `id_evento`, e `SANGRIA`/`ENTRADA_ADICIONAL` sempre sem.

### D-D — Devolução parcial (L6) — DECIDIDO: opção 2 (2026-12-04), implementada na Tarefa 3

**Contexto.** A devolução em dinheiro precisa cobrir a venda cancelada inteira (já suportada pela 011) e a
devolução de parte dos itens sem cancelar a venda. Hoje o banco só sabe "venda concluída" ou "venda cancelada".
Para a parcial, falta registrar **quais itens e quantas unidades voltaram**, por quem, quando e por quê, e
refletir isso no caixa, no estoque e na receita. Fato relevante: 4 consultas do dashboard em
`EventoRepository` filtram `status = 'CONCLUIDA'`.

**Opção 1: quantidade devolvida em `item_evento` + status `PARCIALMENTE_DEVOLVIDA`**
- Schema: `item_evento.quantidade_devolvida INT NOT NULL DEFAULT 0` (`CHECK` entre 0 e `quantidade`);
  novo valor no enum `tbl_evento.status`.
- Caixa: `DEVOLUCAO_DINHEIRO` com `id_evento` (já existe). Estoque: `movimento_estoque` com tipo novo
  `DEVOLUCAO` (ou `CANCELAMENTO`). Dose: `movimento_volume.CANCELAMENTO`. View: o dinheiro já entra por
  `devolucoes_dinheiro`; estorno no Pix/cartão de devolução parcial não aparece em lugar nenhum.
- Manutenção/acoplamento: **ruim**. O novo status tira a venda das 4 consultas do dashboard que filtram
  `CONCLUIDA` (a venda some inteira, não só a parte devolvida). Exige mexer no enum Java `StatusVenda` e em
  toda consulta de receita. Guarda só o total devolvido: se houver duas devoluções na mesma venda, perde quem,
  quando e o motivo de cada uma (o `movimento_caixa` tem o valor, mas não os itens).
- Desempenho: ótimo (sem tabela nova). Esforço: baixo no banco, médio-alto no back-end (revisar consultas).

**Opção 2: tabelas próprias `devolucao` (cabeçalho) e `devolucao_item` (itens)** — *recomendada*
- Schema: `devolucao` (`id_devolucao`, `id_evento`, `id_caixa`, `id_funcionario`, `motivo`, `valor_total`,
  `id_forma_reembolso`, `criado_em`) e `devolucao_item` (`id_devolucao`, `id_produto`, `quantidade`,
  `valor`, `retorna_estoque`). `movimento_caixa` ganha `id_devolucao` (FK opcional). A venda continua
  `CONCLUIDA`; o cancelamento total continua como está na 011.
- Caixa: a parte em dinheiro vira `DEVOLUCAO_DINHEIRO` com `id_evento` e `id_devolucao` (D-A continua valendo).
  Estoque: `movimento_estoque` com tipo `DEVOLUCAO` e `id_evento`, só para os itens com `retorna_estoque = 1`.
  Dose: `movimento_volume.CANCELAMENTO`. View: o dinheiro já entra por `devolucoes_dinheiro`; uma coluna nova
  `estornos_eletronicos` (devoluções com reembolso não em dinheiro) completa a D-C.
- Manutenção/acoplamento: **boa**. Não muda o significado de `status` nem das consultas atuais; histórico
  completo (várias devoluções por venda, cada uma com autor, motivo e itens); a receita líquida sai de uma view
  (`total - devoluções`). Tabelas do monólito, com FK para `tbl_evento` (permitido: não são de microsserviço).
- Desempenho: um `LEFT JOIN` a mais, por `id_evento` indexado; irrelevante no volume da adega.
- Esforço: médio no banco (2 tabelas, 1 coluna, 1 valor de enum, view) e médio no back-end (use case novo).

**Opção 3: devolução como novo evento em `tbl_evento` (`tipo = 'DEVOLUCAO'`, `id_evento_origem`)**
- Reaproveita `item_evento` para os itens devolvidos.
- Caixa/estoque/view: como na opção 2, mas a devolução fica misturada às vendas.
- Manutenção/acoplamento: **ruim**. Muda o enum `tbl_evento.tipo` e o `TipoEvento` Java; consultas que não
  filtram `tipo` passam a somar devoluções como venda; `evento_pagamento` não representa reembolso
  (`CHECK` de valores não negativos); os `CHECK`s de total/subtotal de venda não se aplicam.
- Desempenho: bom. Esforço: médio, com risco alto de regressão em relatórios.

**Recomendação: opção 2.** É a única que guarda o histórico item a item sem mudar o significado de
`status`/`tipo` que o dashboard e o Daily Report já usam, e encaixa nas regras da 011 (D-A, D-B, D-C).

**Perguntas que a D-D também precisa responder (regras de negócio, não inventadas aqui):**
1. O reembolso pode ser em Pix/cartão, ou toda devolução é em dinheiro?
2. Item devolvido sempre volta ao estoque, ou pode ir para perda (avariado)?
3. A devolução parcial tem prazo ou exige permissão própria (ex.: `vendas_devolver`)?
4. A devolução pode ser feita num caixa diferente do caixa da venda (ex.: no dia seguinte)? A 011 já permite.

### Mensagem de commit sugerida

```
feat(database): adiciona regras de sangria, devolução e cancelamento de venda no caixa

- migration 011: CHECKs de cancelamento completo, motivo obrigatório e devolução
  ligada à venda; tipo CANCELAMENTO em movimento_volume; coluna
  recebimentos_eletronicos_cancelados em vw_caixa_resumo
- script_create_database.sql com as mesmas regras
- cenários de aceite do passo 2 com teste de idempotência da 011
- cenário do Step 0 ajustado: devolução em dinheiro aponta para a venda
```

---

## Tarefa 3 — Migration 012: devolução parcial (2026-12-04)

**Status:** concluída (commit `b098b37`). D-E decidida em 2026-12-04: opção 1 (aprovada como "A"), soma no serviço.
Texto original: itens 1 a 4 concluídos. Nenhum SQL executado no banco. Um ponto pedido não cabe em `CHECK` no
MySQL e virou a decisão **D-E** (abaixo, **PRECISO DE DECISÃO**). A 012 ainda não foi commitada; se a D-E
mudar o schema, dá para ajustar a própria 012 antes do commit.

### O que foi feito

| Arquivo | Alteração |
|---|---|
| `migrations/012_devolucao_parcial.sql` | **novo**, idempotente: tabelas `devolucao` e `devolucao_item`; `movimento_caixa.id_devolucao` (FK opcional + `CHECK` "só em `DEVOLUCAO_DINHEIRO`"); `DEVOLUCAO` em `movimento_estoque.tipo`; coluna `estornos_eletronicos` na `vw_caixa_resumo` (o esperado não muda) |
| `script_create_database.sql` | seções novas 21 (`devolucao`) e 22 (`devolucao_item`); view passou a 23 e triggers a 24; `id_devolucao` e `chk_movimento_caixa_devolucao` em `movimento_caixa` (seção 17, FK por `ALTER` depois da seção 21); `DEVOLUCAO` no enum da seção 20 |
| `validacao/cenarios_aceite_devolucao_parcial.sql` | **novo**: pré-requisito (011 aplicada), parte 1 aplica a 012 duas vezes e compara a assinatura do schema, parte 2 testa as regras com `ROLLBACK` (38 cenários) |
| `CLAUDE.md`, `README.md` | linha da 012; novo arquivo de validação; tabelas novas |

Observação: o `script_create_database.sql` está gravado no repositório com CRLF e sem quebra de linha no fim.
Mantive exatamente esse formato; com outro final, o Git mostra o arquivo inteiro como alterado.

### CHECKs pedidos × onde ficaram

| Regra | Onde |
|---|---|
| `quantidade > 0` | `chk_devolucao_item_quantidade` |
| `valor >= 0` | `chk_devolucao_item_valor` e `chk_devolucao_valor` (`valor_total`) |
| motivo não vazio | `chk_devolucao_motivo` |
| devolução em dinheiro sempre com `id_evento` (D-A) | `devolucao.id_evento NOT NULL` + `chk_movimento_caixa_evento` da 011 (`DEVOLUCAO_DINHEIRO` ⇔ `id_evento`) |
| soma dos itens = `valor_total` | **não é possível como `CHECK`** (o MySQL só valida a própria linha). Fica no serviço até a D-E |

### Os dois lados das 4 perguntas em aberto (o schema aceita ambos)

| Pergunta | Como o schema deixa aberto |
|---|---|
| Reembolso em qualquer forma? | `devolucao.id_forma_reembolso` → qualquer linha de `dmsao_forma_pagamento` (cenários com dinheiro, Pix, crédito e fiado) |
| Item volta ao estoque ou vai para perda? | `devolucao_item.retorna_estoque` por linha, **sem valor padrão** (o serviço sempre informa); o mesmo produto pode ter duas linhas |
| Devolução em caixa diferente do da venda? | `devolucao.id_caixa` e `movimento_caixa.id_caixa` não dependem de `tbl_evento.id_caixa` |
| Permissão própria? | nada no banco |

Escolhas minhas que valem conferir: `devolucao.id_caixa` é `NOT NULL` (toda devolução acontece num caixa,
como a venda, que hoje exige caixa aberto); o fiado não entra em `estornos_eletronicos` (é abatimento de dívida,
não estorno), coerente com `recebimentos_eletronicos`, que também exclui o fiado.

### Regras para o back-end implementar (o banco não barra)

1. **Quantidade devolvida <= quantidade vendida**, por venda e produto, somando todas as devoluções anteriores.
   Travar a venda (`SELECT ... FOR UPDATE` em `tbl_evento`) antes de somar, para duas devoluções simultâneas
   não passarem juntas do limite. Só aceitar produto que esteja em `item_evento` da venda.
2. **Soma de `devolucao_item.valor` = `devolucao.valor_total`** (enquanto a D-E não for decidida).
3. Venda `CANCELADA` não aceita devolução parcial (já foi estornada inteira); a venda continua `CONCLUIDA` depois
   de uma devolução parcial.
4. Reembolso em dinheiro (`eh_dinheiro = 1`): na mesma transação, gravar `movimento_caixa` `DEVOLUCAO_DINHEIRO`
   com `valor = valor_total`, `id_evento = devolucao.id_evento`, `id_devolucao` e `id_caixa = devolucao.id_caixa`.
   Outras formas não geram `movimento_caixa`.
5. Reembolso em fiado: abater `tbl_cliente.saldo_devedor` (sem movimento de caixa).
6. `retorna_estoque = 1`: gravar `movimento_estoque` tipo `DEVOLUCAO` (+quantidade, com `id_evento`).
   `retorna_estoque = 0`: nenhum movimento de estoque (a unidade já saiu na venda). Dose devolvida que volta à
   garrafa usa `movimento_volume` `CANCELAMENTO` (011).
7. Mapear no Java: `DEVOLUCAO` em `TipoMovimentoEstoque`; entidades `Devolucao` e `DevolucaoItem`;
   `idDevolucao` em `MovimentoCaixa` (quando a entidade existir).

Consultas de conferência (prontas no cenário da 012, podem ir para um relatório ou para o Daily Report):

```sql
-- devoluções com soma dos itens diferente do valor_total
SELECT d.id_devolucao, d.valor_total, COALESCE(i.soma, 0) AS soma_itens
FROM devolucao d
LEFT JOIN (SELECT id_devolucao, SUM(valor) AS soma FROM devolucao_item GROUP BY id_devolucao) i
       ON i.id_devolucao = d.id_devolucao
WHERE COALESCE(i.soma, 0) <> d.valor_total;

-- produtos devolvidos acima do vendido
SELECT x.id_evento, x.id_produto, x.devolvido, ie.quantidade AS vendido
FROM (SELECT d.id_evento, di.id_produto, SUM(di.quantidade) AS devolvido
      FROM devolucao d JOIN devolucao_item di ON di.id_devolucao = d.id_devolucao
      GROUP BY d.id_evento, di.id_produto) x
LEFT JOIN item_evento ie ON ie.id_evento = x.id_evento AND ie.id_produto = x.id_produto
WHERE ie.quantidade IS NULL OR x.devolvido > ie.quantidade;
```

### D-E — Garantir "soma dos itens = valor_total" — DECIDIDO (2026-12-04): opção 1, só no serviço do back-end; schema inalterado

**Contexto.** Foi pedido um `CHECK`, mas o MySQL só aceita `CHECK` sobre a própria linha e não tem constraint
adiada para o fim da transação: o cabeçalho é gravado antes dos itens, então qualquer validação a cada linha
falharia no meio do caminho.

1. **Só no serviço + consulta de conferência** (como está na 012).
   Manutenção: regra num lugar só (o use case), igual à regra de quantidade; sem trigger.
   Desempenho: nenhum custo no banco. Esforço: baixo. Risco: um bug no serviço grava inconsistência (detectada
   pela conferência, não impedida).
2. **Trigger em `devolucao_item`** que barra quando a soma dos itens **passa** do `valor_total`; a igualdade
   final continua no serviço.
   Manutenção: regra dividida entre banco e serviço; exige privilégio de trigger (erro 1419 com binlog, o mesmo
   problema da 008). Desempenho: um `SUM` por item gravado (desprezível). Esforço: médio. Proteção parcial.
3. **Não gravar `valor_total`**: calcular a partir dos itens numa view (`vw_devolucao`), e a view do caixa soma
   pelos itens. A inconsistência deixa de existir.
   Manutenção: melhor integridade, mas muda o que foi pedido e a coluna some antes de existir. Desempenho: um
   join a mais na view do caixa. Esforço: baixo agora (a 012 não foi commitada), alto depois.

**Recomendação: opção 1.** Mantém o padrão do projeto (regras entre tabelas no serviço, sem triggers por causa
do erro 1419) e a conferência mostra qualquer desvio. Se preferirem integridade garantida pelo banco, a 3 é
melhor que a 2, mas precisa ser decidida **antes** do commit da 012.

### Como executar (PowerShell, na raiz do repositório `database`)

1. Faça backup. A 011 precisa estar aplicada (rode antes `cenarios_aceite_caixa_passo2.sql`).
2. `mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_devolucao_parcial.sql"`
   (aplica a 012 duas vezes e roda os cenários).
3. A última linha deve ser `TODOS OS CENÁRIOS PASSARAM`.

### Mensagem de commit sugerida

```
feat(database): adiciona devolução parcial de venda

- migration 012: tabelas devolucao e devolucao_item, movimento_caixa.id_devolucao,
  tipo DEVOLUCAO em movimento_estoque e coluna estornos_eletronicos em vw_caixa_resumo
- script_create_database.sql com as mesmas tabelas e regras
- cenários de aceite da devolução parcial com teste de idempotência da 012
- documenta as regras que ficam no serviço (quantidade e soma dos itens)
```

---

## Tarefa 4 — Índices da listagem paginada de caixas (2026-12-04)

**Status:** concluída. Faltavam 2 índices; criada `migrations/013_indices_listagem_caixa.sql` (não executada).

### Índices que já existiam em `caixa` (006)

| Índice | Colunas |
|---|---|
| `PRIMARY` | `id_caixa` |
| `idx_caixa_status` | `status, aberto_em` |
| `idx_caixa_responsavel` | `id_funcionario_responsavel, status` (também atende a FK `fk_caixa_responsavel`) |
| `fk_caixa_fechamento` (automático da FK) | `id_funcionario_fechamento` |

### Cobertura por combinação de filtros (ordem `aberto_em DESC, id_caixa DESC`)

| Filtros | Antes da 013 | Depois da 013 |
|---|---|---|
| nenhum | varre a tabela + ordena | `idx_caixa_aberto` (já na ordem) |
| status | `idx_caixa_status` | igual |
| período | **sem índice** (`aberto_em` não é a 1ª coluna de nenhum) | `idx_caixa_aberto` |
| responsável | `idx_caixa_responsavel` + ordenação em memória | `idx_caixa_responsavel_aberto` (já na ordem) |
| status + período | `idx_caixa_status` | igual |
| responsável + status | `idx_caixa_responsavel` + ordenação | igual (ou `idx_caixa_responsavel_aberto`, a critério do otimizador) |
| responsável + período | só o responsável usa índice | `idx_caixa_responsavel_aberto` |
| os três | só o responsável + status | `idx_caixa_responsavel_aberto` (status filtrado nas poucas linhas do responsável) |

Não removi nem alterei os índices da 006: `idx_caixa_responsavel (…, status)` serve à FK e ao
`existsByResponsavelIdFuncionarioAndStatus` da abertura de caixa. Fica uma sobreposição pequena entre os dois
índices do responsável; o custo é desprezível (poucos caixas por dia).

Contexto de volume: são poucos caixas por dia (milhares de linhas por ano). Hoje qualquer consulta é rápida
mesmo sem índice; os índices garantem que a listagem continue assim com o crescimento e sem ordenação em memória.

### Orientações para o back-end (para os índices serem usados)

1. Ordenar por `aberto_em DESC, id_caixa DESC` e paginar por cursor nesse par:
   `WHERE (aberto_em < :cursorData OR (aberto_em = :cursorData AND id_caixa < :cursorId))`. O padrão atual
   do projeto (`id < :before ORDER BY id DESC`) também funciona, mas com filtros de status/responsável o
   MySQL precisa ordenar em memória.
2. Filtro de período com intervalo semiaberto, sem função na coluna:
   `aberto_em >= :inicio AND aberto_em < :fimMaisUmDia`. Evitar `DATE(aberto_em) = ...`, que impede o uso do índice.
3. Filtros opcionais no padrão já usado no `CursorQueryRepository` (`:x IS NULL OR coluna = :x`) funcionam
   bem com o Connector/J padrão, que envia os valores já inseridos na consulta.

### Arquivos

| Arquivo | Alteração |
|---|---|
| `migrations/013_indices_listagem_caixa.sql` | **novo**, idempotente: `idx_caixa_aberto (aberto_em)` e `idx_caixa_responsavel_aberto (id_funcionario_responsavel, aberto_em)` |
| `script_create_database.sql` | os dois índices na tabela `caixa` (seção 16) |
| `CLAUDE.md`, `README.md` | linha/nota da 013 |

### Como aplicar (PowerShell, na raiz do repositório `database`)

`mysql --default-character-set=utf8mb4 -u root -p -e "source migrations/013_indices_listagem_caixa.sql"`
(pode rodar duas vezes; na segunda não faz nada). Conferir com `SHOW INDEX FROM caixa;`.

### Mensagem de commit sugerida

```
perf(database): adiciona índices para a listagem paginada de caixas

- migration 013: idx_caixa_aberto e idx_caixa_responsavel_aberto
  (filtros por período e responsável + período, ordem por aberto_em)
- script_create_database.sql com os mesmos índices
- documenta a migration no CLAUDE.md e no README
```

---

## Tarefa 5 — Índices do dashboard (item 12) (2026-12-04)

**Status:** concluída. Faltava 1 índice; criada `migrations/014_indices_dashboard.sql` (não executada).
A 013 (Tarefa 4) ainda não estava commitada; a 014 é independente dela.

### Cobertura por consulta

| Consulta do dashboard | Índice usado | Situação |
|---|---|---|
| Vendas por período (`tipo='VENDA' AND status='CONCLUIDA' AND data_hora_evento` em intervalo) | `idx_evento_tipo_status_data` (010) | atende |
| Vendas de um caixa | `idx_evento_caixa` (010) | atende (um caixa ≈ um turno: poucas linhas) |
| Vendas por caixa num período (`GROUP BY id_caixa`) | `idx_evento_tipo_status_data` + agrupamento | atende |
| Vendas por funcionário no período | `idx_evento_funcionario_data` (010) | atende |
| Itens das vendas do período/caixa | PK `item_evento (id_evento, id_produto)` via join | atende |
| Itens por produto (mais vendidos) | índice automático da FK `fk_item_produto (id_produto)` | atende |
| Pagamentos das vendas (por forma) | `idx_evento_pagamento_evento` (004) + join em `dmsao_forma_pagamento` (5 linhas) | atende |
| Devoluções de um caixa | `idx_devolucao_caixa (id_caixa, criado_em)` (012) | atende |
| **Devoluções por período (sem caixa)** | nenhum índice começava por `criado_em` | **faltava → `idx_devolucao_criado`** |
| Itens devolvidos | `idx_devolucao_item_devolucao` (012) | atende |
| Produtos para reposição (`qtd_unidade <= qtd_minimo`) | nenhum | **sem índice de propósito** (abaixo) |

**Por que `tbl_produto` fica sem índice:** a condição compara duas colunas da mesma linha, e um índice B-tree comum
não serve para isso; o MySQL lê a tabela inteira de qualquer forma. A tabela tem centenas de produtos, e essa
leitura é instantânea. Um índice funcional (`INDEX ((qtd_unidade - qtd_minimo))`, MySQL 8.0.13+) resolveria, mas
obrigaria a consulta a usar exatamente essa expressão e seria atualizado a cada venda (o `qtd_unidade` muda em
toda venda). Só vale a pena se o catálogo crescer para dezenas de milhares de itens.

Não criei índice "de cobertura" (ex.: `tipo, status, data_hora_evento, id_caixa, total`): ele evitaria ler as
linhas da venda, mas no volume da adega (milhares de vendas por mês) o ganho não paga o custo a mais em cada venda.

### Orientações para o back-end (sem isto, os índices não são usados)

As consultas atuais do dashboard em `EventoRepository` aplicam função na coluna de data:
`MONTH(data_hora_evento) = MONTH(CURDATE())`, `YEAR(...)` e `DATE(data_hora_evento) = CURDATE()` /
`BETWEEN :dataInicio AND :dataFim`. Com função na coluna o MySQL não usa `idx_evento_tipo_status_data` para o
período e lê todas as vendas. Trocar por intervalo semiaberto, calculado no Java (America/Sao_Paulo):

```sql
-- mês atual
AND e.data_hora_evento >= :inicioDoMes AND e.data_hora_evento < :inicioDoProximoMes
-- dia / período
AND e.data_hora_evento >= :dataInicio AND e.data_hora_evento < :dataFimMaisUmDia
```

O `GROUP BY DATE(e.data_hora_evento)` do gráfico pode continuar: a função no `GROUP BY` não atrapalha o índice,
só a do `WHERE`. O mesmo vale para `devolucao.criado_em` e `caixa.aberto_em`.

Outros cuidados:
- Receita líquida do período = vendas `CONCLUIDA` − devoluções do período (`devolucao.valor_total`); vendas
  `CANCELADA` já ficam fora pelo `status`.
- Reposição: filtrar `ativo = 1` e as categorias que contam estoque em unidades (`BEBIDA_UNIDADE`, `DIVERSOS`,
  sem doses filhas `id_produto_pai`), a mesma regra dos alertas de estoque.
- Agregar por caixa direto da `vw_caixa_resumo` quando o dado for de caixa (esperado, dinheiro, eletrônicos,
  estornos), para não duplicar a fórmula.

### Arquivos

| Arquivo | Alteração |
|---|---|
| `migrations/014_indices_dashboard.sql` | **novo**, idempotente: `idx_devolucao_criado (criado_em)` |
| `script_create_database.sql` | o índice na tabela `devolucao` (seção 21) |
| `CLAUDE.md`, `README.md` | linha/nota da 014 |

### Como aplicar (PowerShell, na raiz do repositório `database`)

`mysql --default-character-set=utf8mb4 -u root -p -e "source migrations/014_indices_dashboard.sql"`
(pode rodar duas vezes). Conferir com `SHOW INDEX FROM devolucao;`. Para ver se uma consulta usa o índice:
`EXPLAIN SELECT ...` (coluna `key`).

### Mensagem de commit sugerida

Se a 013 e a 014 forem no mesmo commit:

```
perf(database): adiciona índices da listagem de caixas e do dashboard

- migration 013: idx_caixa_aberto e idx_caixa_responsavel_aberto (listagem paginada de caixas)
- migration 014: idx_devolucao_criado (devoluções por período no dashboard)
- script_create_database.sql com os mesmos índices
- documenta as migrations no CLAUDE.md e no README
```

Se forem separados, a da 013 está na Tarefa 4 e a da 014 é:

```
perf(database): adiciona índice de devoluções por período para o dashboard
```

---

## Tarefa 6 — Organização: .gitignore, script de aplicação e documentação (2026-12-04)

**Status:** concluída. Sem mudança de schema, sem SQL executado.

- `.gitignore` (novo): `backup-*.sql` e `*.bak`. Conferido com `git check-ignore`: o
  `backup-adega_underground-20261204-202928.sql` está ignorado; o arquivo não foi apagado nem movido.
- `aplicar-migrations.ps1` → `scripts/aplicar-migrations.ps1`. O script entra sozinho na raiz do repositório
  (`$PSScriptRoot\..`), então os caminhos relativos continuam valendo e o backup continua sendo gravado na raiz.
  A conferência dos cenários deixou de depender dos acentos: passa se o código de saída do `mysql` for 0, a saída
  tiver `PASSARAM` e não tiver nenhuma linha `FAIL`. A saída também passa a ser lida em UTF-8 (só durante o
  script). Os 3 arquivos de cenários rodam na ordem certa, se existirem, e o script sai com código 1 se algum falhar.
  O `diagnostico_pre_migracao.sql` ficou de fora: ele é para as migrations 003 a 010.
  Verificado: o parser do PowerShell aceita o script e a regra de conferência foi testada com saídas simuladas
  (acentos quebrados com tudo PASS, uma linha FAIL e erro do mysql). O script não foi executado contra o banco.
- `README.md`: seção "Aplicar as migrations 011 a 014 com o script" (política de execução, `-MysqlBin`,
  `-Usuario`, `-SemCenarios`, backup e restauração, quando rodar, como ler o resultado).
- `CLAUDE.md`: sem alteração pendente (as linhas 011 a 014 foram commitadas em `f6a13fd`, `b098b37` e
  `23a873b`). Conferido contra as migrations: coerente. Pontos desatualizados, não alterados: a branch citada
  (`feat/notification-stock-alert-table`) não é a atual, e as decisões D-A a D-E só estão neste ANDAMENTO.md,
  que não é versionado.

Mensagem de commit sugerida:

```
chore: ignora backups do banco e move script de migrations para scripts/

- .gitignore com backup-*.sql e *.bak (backups contêm dados do banco)
- scripts/aplicar-migrations.ps1 roda da raiz do repositório e confere os
  cenários pelo código de saída e por PASSARAM, sem depender da acentuação
- README documenta o uso do script (política de execução, -MysqlBin, backup)
```

---

## Tarefa 7 — Auditoria dos itens 7, 11 e 14 (2026-12-04)

**Status:** só análise; nenhum arquivo de schema alterado, nenhuma migration criada.
Fontes: `script_create_database.sql`, migrations 004 (desconto, fora do intervalo pedido mas é onde está),
007 a 014 e as consultas atuais do back-end.

### Item 7 — Volume e garrafa aberta: estrutura existe

| Necessidade | Onde está |
|---|---|
| Garrafa com ml inicial/atual, status `ABERTO`/`FECHADO`/`ESGOTADA`, `aberta_em`, `esgotada_em`, `versao` | `tbl_unidade_bebida` (009) |
| ml nunca negativo nem acima do inicial; `ESGOTADA` só com 0 ml | `chk_unidade_volume`, `chk_unidade_esgotada` (009) |
| Razão de ml: `ABERTURA`, `VENDA`, `AMOSTRA`, `PERDA`, `AJUSTE`, `CANCELAMENTO` | `movimento_volume` (009 + 011) |
| Saldo do razão coerente e sentido do movimento por tipo | `chk_movimento_volume_saldo`, `chk_movimento_volume_sentido` |
| Índices: por garrafa e data, por venda | `idx_movimento_volume_unidade (id_unidade_bebida, criado_em)`, `idx_movimento_volume_evento` |

Lacunas (nenhuma impede o item; são decisões ou endurecimentos):
1. `movimento_volume.motivo` e `id_funcionario` são opcionais, inclusive em `PERDA`/`AMOSTRA`/`AJUSTE`.
   Se o item 7 exigir motivo e autor nessas saídas, falta um `CHECK` (regra de negócio a confirmar).
2. Sem `CHECK` de coerência de datas: `ABERTO` ⇒ `aberta_em`, `ESGOTADA` ⇒ `esgotada_em`. Os dados de exemplo
   têm garrafas `ABERTO` sem `aberta_em` e uma `ABERTO` com 0 ml (já apontada no diagnóstico, item 6), então
   o `CHECK` só entraria depois de corrigir esses dados.
3. Nada limita a 1 garrafa aberta por produto. O back pega a primeira aberta com ml (`findFirst...OrderById`),
   então funciona com várias; limitar ou não é regra de negócio.

### Item 11 — Desconto: estrutura existe (migration 004)

| Necessidade | Onde está |
|---|---|
| Desconto gravado na venda: tipo, percentual, valor, quem autorizou | `tbl_evento.desconto_tipo`, `desconto_percentual`, `desconto_valor`, `id_funcionario_desconto` (FK) |
| Subtotal e total gravados; preço praticado por item | `tbl_evento.subtotal`, `total`; `item_evento.preco_unitario`, `subtotal_item` |
| `total = subtotal − desconto`, desconto >= 0, percentual 0 a 100, desconto <= subtotal (via `total >= 0`) | `chk_evento_total`, `chk_evento_desconto_valor`, `chk_evento_desconto_pct`, `chk_evento_valores` |

Lacunas:
1. Sem `CHECK` de coerência do desconto: `desconto_valor > 0` ⇒ `desconto_tipo` e `id_funcionario_desconto`
   preenchidos; `PERCENTUAL` ⇒ `desconto_percentual` preenchido. Vendas antigas (backfill da 005) precisariam ser
   verificadas antes.
2. Desconto só no nível da venda; não há desconto por item. Se o item 11 pedir desconto por item, falta coluna
   em `item_evento` (a confirmar).

### Item 14 — Histórico de preços: estrutura existe (007 + 008)

| Necessidade | Onde está |
|---|---|
| Preço anterior e novo, usuário, data, origem (`INICIAL`/`APLICACAO`/`BANCO`) | `historico_preco_produto` (007) |
| Gravação automática em toda mudança de preço e no cadastro | triggers `trg_produto_historico_preco_bu` e `_ai` (008) |
| Usuário vem da aplicação | `tbl_produto.preco_alterado_por`, preenchido no `ProdutoController` |
| Índices: por produto e data, por data, por usuário | `idx_historico_preco_produto_data`, `idx_historico_preco_data`, índice da FK `id_funcionario` |

Lacunas:
1. Depende da 008. Onde a 008 não roda (erro 1419, ex.: RDS), **nada grava o histórico**: o back-end não tem
   entidade nem código para gravar `historico_preco_produto`. É código do back, não schema.
2. Só o preço de venda tem histórico; `custo_unitario` não. Se o item 14 incluir custo, falta (a confirmar).
3. `fk_historico_preco_produto` é `ON DELETE CASCADE`: excluir um produto de verdade apaga o histórico dele.
   Hoje a exclusão é lógica (`ativo`), então só importa se houver `DELETE` físico.

### Consultas sem índice adequado

| Consulta | Situação |
|---|---|
| Histórico de preço por produto / por período / por usuário | **atendida** pelos índices da 007 (o back ainda não tem essa consulta) |
| Movimentos de ml e de estoque de uma venda (`findByIdEvento...`, usados no cancelamento e na devolução) | atendida (`idx_movimento_*_evento`) |
| **Perdas (e amostras) por período** em `movimento_volume` e `movimento_estoque` (`tipo = 'PERDA' AND criado_em` em intervalo) | **sem índice**: os índices começam por garrafa/produto ou por venda. Leria a tabela inteira, e essas são as tabelas que mais crescem (uma linha por item vendido). Índice sugerido: `(tipo, criado_em)` nas duas |
| Perdas registradas como `tbl_evento.tipo = 'PERDA'` por período | parcial: `idx_evento_tipo_status_data` só usa o período se a consulta também filtrar `status` (perda fica `CONCLUIDA`) |
| Garrafa aberta do produto, com trava (`findFirstByProduto...AndStatus`, `FOR UPDATE`) | funciona pelo índice da FK `id_produto`, mas percorre e trava todas as garrafas do produto, incluindo as `ESGOTADA` antigas. Com o tempo, `(id_produto, status)` reduziria leitura e trava |
| `findByStatus` em `tbl_unidade_bebida` | sem índice em `status`; tabela pequena, aceitável |

O back-end ainda não tem a consulta de perdas: hoje há só a permissão `estoque_perdas`. Ainda não está decidido
onde a perda "mora" (`tbl_evento` tipo `PERDA`, `movimento_estoque`/`movimento_volume` tipo `PERDA`, ou ambos).
Isso define qual índice criar.

### Para decidir antes de uma migration 015 (nada foi criado)

- Índices de perdas: `(tipo, criado_em)` em `movimento_volume` e `movimento_estoque`; `(id_produto, status)` em
  `tbl_unidade_bebida`.
- `CHECK`s opcionais: motivo/autor obrigatórios em perda/amostra/ajuste; datas da garrafa; coerência do desconto.
- Perguntas de negócio: desconto por item? histórico de custo? 1 garrafa aberta por produto? onde a perda é gravada?

## Tarefa 8 — Migration 015: índices de perdas e autor/motivo no ml (2026-12-05)

**Contagem antes do CHECK (sem executar SQL no banco):** `movimento_volume` tem 0 linhas no backup
`backup-adega_underground-20261204-202928.sql` e nenhum `INSERT` nos dados de exemplo do script principal.
Os cenários existentes (step0, caixa_passo2) já gravam AMOSTRA com funcionário e motivo. Resultado: 0 violações
encontradas, por isso o CHECK foi criado sem precisar das opções (corrigir dados / só novas linhas / não criar).
Rede de segurança: a 015 usa `adega_mig_add_check_if_clean`; se o banco real tiver linhas ruins criadas depois do
backup, ela mostra AVISO e não cria o CHECK, e o cenário "CHECK existe" falha. O cenário também mostra a contagem.

**Criado:**
- `migrations/015_perdas_indices_e_motivo_volume.sql` (idempotente, padrão da 014):
  - `idx_movimento_volume_tipo_criado (tipo, criado_em)` e `idx_movimento_estoque_tipo_criado (tipo, criado_em)`;
  - `idx_unidade_produto_status (id_produto, status)`; o índice automático da FK `fk_unidade_produto` fica redundante
    e o MySQL pode removê-lo (a FK passa a usar o novo);
  - `chk_movimento_volume_responsavel`: `tipo NOT IN ('PERDA','AMOSTRA','AJUSTE') OR (id_funcionario IS NOT NULL
    AND motivo IS NOT NULL AND CHAR_LENGTH(TRIM(motivo)) > 0)`. O `motivo IS NOT NULL` é obrigatório: sem ele, motivo
    NULL daria resultado NULL e o CHECK deixaria a linha passar.
- `validacao/cenarios_aceite_migration_015.sql`: pré-requisito 011, contagem de violações, 015 aplicada duas vezes
  (assinatura de índices e CHECKs), 23 cenários; última linha `TODOS OS CENÁRIOS PASSARAM`.

**Atualizado:** `script_create_database.sql` (CRLF e final sem newline mantidos), `README.md` (tabela de arquivos,
nota 10 de "Banco já existente", tabela do Step 0) e `CLAUDE.md` (linha da 015).

**Fora (decisão do desenvolvedor):** CHECK de datas da garrafa, coerência do desconto, desconto por item, histórico de custo.

**Para o back (item 7):** ao gravar PERDA, AMOSTRA ou AJUSTE em `movimento_volume`, enviar `id_funcionario` e `motivo`.
Consultas de perdas por período com intervalo semiaberto (`criado_em >= :inicio AND criado_em < :fim`) e `tipo = ...`.

**Pendente:** a 015 não está em `scripts/aplicar-migrations.ps1` (não foi pedido); aplicar manualmente ou incluir depois.

**Commit sugerido:** `feat(migrations): adiciona migration 015 com índices de perdas e autor e motivo obrigatórios no ml`

## Tarefa 9 — 015 no script de aplicação (2026-12-05)

- `scripts/aplicar-migrations.ps1`: migrations 011 a 015 e cenários step0, caixa_passo2, devolucao_parcial e
  migration_015 (nessa ordem; a 015 exige a 011, aplicada antes pelo caixa_passo2). Cabeçalho atualizado.
- `README.md`: seção "Aplicar as migrations 011 a 015 com o script", linha da tabela de arquivos e aviso sobre a
  linha `AVISO` da 015; removida a nota de que a 015 não estava no script.
- Sintaxe do .ps1 não validada nesta tarefa (a validação pelo parser do PowerShell foi bloqueada); a mudança é só
  dois itens novos nas listas.
- Commit sugerido: `chore(scripts): inclui migration 015 e seu cenário no script de aplicação`

## Tarefa 10 — Auditoria do RECEBIMENTO de fiado (D-T = 1) e lacunas dos itens 15, 16 e 18 (2026-12-05)

**Status:** auditoria concluída; **migration 016 parada** na decisão D-V (abaixo). Nada criado em `migrations/`,
`validacao/`, script principal, README, CLAUDE.md ou `.ps1`.

### 1. O schema aceita um evento RECEBIMENTO? Sim, sem mudança

| Ponto | Situação |
|---|---|
| `tbl_evento.tipo` | ENUM já tem `RECEBIMENTO` |
| `NOT NULL` | só `tipo`, `tbl_funcionario_id_funcionario`, `desconto_valor` (default 0), `status` (default `CONCLUIDA`), `valores_estimados` (default 0). Nada exclusivo de venda é obrigatório |
| `chk_evento_valores`, `chk_evento_desconto_*` | passam com `desconto_valor = 0` e valores >= 0 |
| `chk_evento_total` | passa com `subtotal = total` (recomendado) ou `subtotal NULL` |
| `chk_evento_cancelamento*` | valem para qualquer tipo (estorno pelo status funciona) |
| FKs | `fk_evento_cliente`, `fk_evento_funcionario`, `fk_evento_caixa` — todas servem |
| `item_evento` | não é exigido (recebimento sem itens) |
| `evento_pagamento` | serve como está (forma, valor recebido/aplicado, troco) |
| Backfill (005 e seção 9 do script) | filtram `tipo = 'VENDA'`; não tocam recebimentos |

Lacunas (endurecimento, não bloqueiam):
- Falta `CHECK (tipo <> 'RECEBIMENTO' OR tbl_cliente_id_cliente IS NOT NULL)` — hoje só o serviço garante.
- Nada impede recebimento pago com forma `FIADO` (regra entre tabelas: fica no serviço).
- "Caixa ABERTO" não é garantido pelo banco (igual à venda; fica na trava do serviço).

### 2. `vw_caixa_resumo` — o ponto que exige decisão

A subconsulta de pagamentos **não filtra `tipo`**: um RECEBIMENTO com `id_caixa` e pagamento em dinheiro **já entra**
em `recebimentos_dinheiro` e, portanto, no `valor_esperado_calculado`; em Pix/cartão já entra em
`recebimentos_eletronicos`; se cancelado e eletrônico, entra em `recebimentos_eletronicos_cancelados` (documentada
como "de vendas canceladas"). Hoje não há RECEBIMENTO com `id_caixa` (o back nunca gravou; o exemplo 5 tem
`id_caixa NULL`), então os números atuais não mudam em nenhuma opção.

Consequência: somar uma coluna nova `recebimentos_fiado_dinheiro` ao esperado, mantendo `recebimentos_dinheiro`
como está, **conta o fiado duas vezes**. Para a fórmula pedida (dinheiro líquido + fiado em dinheiro como parcelas
separadas) é preciso restringir `recebimentos_dinheiro` a vendas — mudança de significado → D-V.

**D-V — como a view separa o recebimento de fiado**
1. **Colunas de detalhe (subconjunto)**: `recebimentos_fiado_dinheiro` e `recebimentos_fiado_eletronicos` novas,
   mas já contidas em `recebimentos_dinheiro`/`recebimentos_eletronicos`; esperado inalterado. 100% aditivo, sem
   risco, back não muda. Contra: o fiado não fica "separado" das colunas atuais (quem somar as duas conta em dobro;
   o rótulo do front "recebimentos" passa a incluir fiado). Esforço: P.
2. **Colunas disjuntas**: `recebimentos_dinheiro`/`recebimentos_eletronicos`/`_cancelados` passam a filtrar
   `tipo = 'VENDA'`; colunas novas `recebimentos_fiado_dinheiro` e `recebimentos_fiado_eletronicos`; esperado =
   fundo + recebimentos_dinheiro + recebimentos_fiado_dinheiro + entradas − sangrias − devoluções. Fórmula exatamente
   a pedida; resultado idêntico com os dados atuais (não há RECEBIMENTO em caixa). Muda o significado de 3 colunas
   (de "tudo" para "vendas") — o back lê `recebimentos_dinheiro`/`_eletronicos` e não precisa mudar código, mas o
   DTO precisa expor as novas. Esforço: P/M.
3. **2 + estorno**: além de 2, colunas novas excluem RECEBIMENTO `CANCELADA` (estorno de pagamento lançado errado
   não exigiria `DEVOLUCAO_DINHEIRO`). Decide também a regra de estorno, ainda não definida no back. Esforço: M.
- **Recomendação: 2.** Deixa o caixa legível (vendas x fiado) sem dupla contagem e sem risco para dados atuais;
  o estorno (3) fica para quando o back definir o cancelamento de recebimento (até lá, estorno em dinheiro =
  `DEVOLUCAO_DINHEIRO` ligado ao recebimento, que o CHECK atual já aceita).

### 3. Lacunas de schema dos outros itens (registro; sem migration)

**Item 15 — composição do combo gravada na venda:** `item_evento` grava só o produto combo; os componentes baixados
aparecem em `movimento_estoque` (tipo `VENDA`, mesmo `id_evento`) sem dizer de qual combo vieram nem a quantidade por
combo. Falta tabela de composição da venda (ex.: evento, combo, componente, quantidade por combo, opcionalmente
valor rateado) para devolução parcial de combo e relatório quando o combo mudar. Em `tbl_combo` faltam
`CHECK (quantidade_produto > 0)` e `CHECK (tbl_produto_id_combo <> tbl_produto_id_produto)`; "componente não é
COMBO" depende de outra tabela (serviço ou trigger).

**Item 16 — promoção por item:** nenhuma estrutura. Falta tabela `promocao` (alvo produto/categoria, tipo de
benefício, valor, vigência início/fim, ativo, autor; índice de vigência) e, em `item_evento`, preço cheio, desconto
da promoção e `id_promocao` (FK opcional), com CHECK de coerência do subtotal do item. Decidir se
`tbl_evento.subtotal` é bruto ou já promocional (o `chk_evento_total` só desconta o manual). A PK
`(id_evento, id_produto)` impede o mesmo produto em duas linhas (relevante só para "leve X pague Y").

**Item 18 — consultas sem índice:**

| Consulta | Situação |
|---|---|
| `movimento_estoque` por produto e período | ok: `idx_movimento_estoque_produto (id_produto, criado_em)` |
| por produto, tipo e período | parcial: usa o índice acima e filtra `tipo` |
| só por período (sem produto nem tipo) | **sem índice** (falta `criado_em`) |
| por responsável e período | **sem índice útil** (só FK em `id_funcionario`) |
| extrato do cliente (vendas fiado + recebimentos) | **sem índice útil** (só FK em `tbl_cliente_id_cliente`; falta `(tbl_cliente_id_cliente, data_hora_evento)`) |
| vendas de um produto por período | parcial: FK em `item_evento.id_produto`, data vem do `tbl_evento` |

Também falta (item 18) `CHECK` de responsável/motivo em `PERDA`/`AMOSTRA`/`AJUSTE` de `movimento_estoque` e de sentido
do delta, como já existe em `movimento_volume`.

## Tarefa 11 — Migrations 016 (recebimento de fiado no caixa) e 017 (endurecimento) (2026-12-05)

Decisões: D-T = 1, D-V = 2 (fechadas). **Nada aplicado no banco do desenvolvedor.**

**Contagem antes (sem executar SQL; backup `backup-adega_underground-20261205-122916.sql`, só leitura dos INSERTs):**

| Item | Linhas que violariam |
|---|---|
| 016: evento não VENDA com caixa e pagamento (mudaria número da view) | 0 (o único RECEBIMENTO, id 5, tem `id_caixa NULL`) |
| 017: PERDA/AMOSTRA/AJUSTE em `movimento_estoque` sem autor ou motivo | 0 (3 linhas, todas VENDA) |
| 017: `tbl_combo.quantidade_produto <= 0` | 0 (3 linhas: 1, 5, 1) |
| 017: combo componente de si mesmo | 0 |
| 017: índices | não se aplica |

Rede de segurança: os CHECKs da 017 usam `adega_mig_add_check_if_clean` (AVISO e não criam se houver linhas ruins
criadas depois do backup); os cenários mostram a contagem real no banco em que rodarem.

**Criado:**
- `migrations/016_recebimento_fiado_no_caixa.sql`: `CREATE OR REPLACE VIEW` (idempotente). Colunas atuais de
  recebimento só `VENDA`; novas no fim `recebimentos_fiado_dinheiro` e `recebimentos_fiado_eletronicos`
  (RECEBIMENTO não cancelado); esperado soma o fiado em dinheiro. Colunas antigas com nome e posição mantidos
  (lista explícita no SELECT externo; `diferenca_calculada` continua na 16ª posição).
- `migrations/017_endurecimento_estoque_combo_indices.sql`: `idx_movimento_estoque_criado`,
  `idx_movimento_estoque_funcionario_criado`, `idx_evento_cliente_data`; `chk_movimento_estoque_responsavel`,
  `chk_combo_quantidade`, `chk_combo_sem_auto_referencia`.
- `validacao/cenarios_aceite_migration_016.sql`: impressão digital (MD5) das 16 colunas antigas antes e depois,
  016 aplicada duas vezes, lista de colunas e 20 regras (recebimento em dinheiro entra uma vez só, eletrônico
  separado, venda/entrada/sangria/cancelamento iguais, recebimento cancelado e na forma FIADO fora, diferença,
  isolamento entre caixas).
- `validacao/cenarios_aceite_migration_017.sql`: contagem de violações, 017 aplicada duas vezes (assinatura de
  índices e CHECKs), índices, CHECKs, FKs preservadas e 19 regras; 25 e 28 cenários no total.

**Atualizado:** `script_create_database.sql` (CRLF e final sem newline mantidos, igual ao HEAD), `README.md`
(tabela de arquivos, notas 11 e 12, seção do script 011 a 017, aviso de ordem da view), `CLAUDE.md` (linhas 016 e
017), `scripts/aplicar-migrations.ps1` (016, 017 e os dois cenários).

**Não validado em MySQL:** tentei subir um MySQL 8.4 temporário isolado (porta 3399, pasta temporária) para rodar
os cenários; a execução de SQL foi negada pela permissão do ambiente. Os arquivos foram revisados só por leitura.
Rodar `.\scripts\aplicar-migrations.ps1` no banco de desenvolvimento é a primeira execução real.

**Para o back (D-T):**
- Pagamento de fiado: `tbl_evento` tipo `RECEBIMENTO`, `tbl_cliente_id_cliente`, `id_caixa` (caixa ABERTO, mesma
  trava da venda), `tbl_funcionario_id_funcionario` e `id_funcionario_executor`, `subtotal = total`,
  `desconto_valor = 0`; `evento_pagamento` com a forma (nunca FIADO) e troco. Travar o cliente (`PESSIMISTIC_WRITE`).
- Estorno de recebimento: marcar `CANCELADA` (data, autor, motivo). **Não** lançar `DEVOLUCAO_DINHEIRO`.
- Ler as colunas novas `recebimentos_fiado_dinheiro` e `recebimentos_fiado_eletronicos` no `CaixaRepository`
  (as atuais continuam com o mesmo nome; agora são só vendas).

**Commit sugerido:** `feat(migrations): adiciona recebimento de fiado no resumo do caixa e endurece estoque, combo e índices`

## Tarefa 12 — Migrations 018 (promoção) e 019 (composição do combo na venda) (2026-12-05)

Decisões: D-Q = 1 (fechada). Promoção no item; desconto manual sobre o subtotal já promocional;
`tbl_evento.subtotal` = soma dos `subtotal_item` já promocionais; `total = subtotal − desconto manual` (sem mudança).
**Nada aplicado no banco do desenvolvedor; nenhum SQL executado** (a execução em MySQL temporário foi negada na
Tarefa 11; não tentei de novo).

**Contagem antes (backup `backup-adega_underground-20261205-122916.sql`, só leitura):**

| CHECK | Linhas que violariam |
|---|---|
| `chk_item_evento_subtotal` (subtotal_item = quantidade × preco_unitario) | 0 de 15 itens (o back grava `preco × quantidade` com escala 2) |
| `chk_item_evento_promocao` | não se aplica a linhas antigas (colunas novas nascem NULL/0) |
| CHECKs de `promocao` e `evento_combo_item` | tabelas novas, vazias |

**Interpretação registrada:** `desconto_promocao` é o desconto da **linha** em R$ (quantidade × desconto por unidade),
para o CHECK ser exato com DECIMAL: `desconto_promocao = quantidade × (preco_cheio − preco_unitario)`. O desconto
percentual por unidade é arredondado pelo serviço antes (ex.: 10% de 9,99 → 1,00; unitário 8,99).

**Criado:**
- `migrations/018_promocao.sql`: tabela `promocao` (`id_promocao`, `nome`, `alvo`, `id_produto`, `id_categoria`,
  `tipo_beneficio`, `valor`, `inicio_vigencia`, `fim_vigencia`, `ativo`, `id_funcionario_criador`, `criado_em`;
  CHECKs nome, alvo×FK, tipo, valor/percentual, vigência, ativo; `idx_promocao_vigencia`). `item_evento`:
  `preco_cheio`, `desconto_promocao`, `id_promocao` + `fk_item_evento_promocao`, `chk_item_evento_subtotal`,
  `chk_item_evento_promocao`. `tipo_beneficio` VARCHAR + CHECK: tipo novo = migration que troca só o CHECK.
- `migrations/019_composicao_combo_na_venda.sql`: `evento_combo_item` (`id_evento`, `id_combo`, `id_componente`,
  `quantidade_por_combo`, `quantidade_total`); PK (evento, combo, componente) = índice por evento; FK composta para
  `item_evento (id_evento, id_produto)`; CHECKs quantidade > 0 e total múltiplo, combo ≠ componente;
  `idx_evento_combo_item_componente`. Sem backfill.
- `validacao/cenarios_aceite_migration_018.sql` (51 cenários): impressão digital de `vw_caixa_resumo` (todas as
  colunas), totais de venda e itens antes/depois; vendas antigas sem preço cheio/desconto; vigência (vigente,
  vencida, futura, inativa, limite semiaberto), produto e categoria; 15 rejeições da promoção; 7 do item; item
  antigo aceito; subtotal/total com desconto manual; FK impede apagar promoção usada.
- `validacao/cenarios_aceite_migration_019.sql` (24 cenários): vendas/itens/estoque/`tbl_combo` idênticos, sem
  backfill, PK/FKs/CHECKs/índice, fotografia do combo 12 × 2, rejeições (FK composta, quantidades, múltiplo,
  auto-referência, PK), combo alterado depois não muda a venda.

**Verificado por leitura:** `chk_evento_total`, `chk_evento_valores` e `chk_item_evento_valores` seguem válidos;
`vw_caixa_resumo` não usa `item_evento`; dashboard e gráfico de exemplo usam `tbl_evento.total` (inalterado).

**Atualizado:** `script_create_database.sql` (colunas e CHECKs em `item_evento`, seções 25 `promocao` + FK e 26
`evento_combo_item`; CRLF e final sem newline mantidos), `README.md` (notas 13 e 14, arquivos, tabelas, seção do
script 011 a 019), `CLAUDE.md` (linhas 018 e 019), `scripts/aplicar-migrations.ps1` (018, 019 e cenários).

**Para o back:** com `ddl-auto=validate`, nada quebra (colunas novas NULL/DEFAULT, tabelas novas não mapeadas).
Ao gravar item com promoção: `preco_cheio`, `preco_unitario = cheio − desconto por unidade`,
`desconto_promocao = quantidade × desconto por unidade`, `id_promocao`. Item sem promoção: `preco_cheio =
preco_unitario`, desconto 0. Combo: gravar `evento_combo_item` depois do `item_evento` do combo.

**Commit sugerido:** `feat(migrations): adiciona promoção por item e composição do combo gravada na venda`

## Tarefa 13 — Migration 020: custo unitário gravado no item da venda (2026-12-06)

Contexto: item 12 do roadmap (lucro bruto estimado "somente quando houver custo confiável registrado para os itens
vendidos"). Decisão aprovada: snapshot do custo no momento da venda em `item_evento`.

**Criado:** `migrations/020_custo_unitario_item_evento.sql` (idempotente, padrão `adega_mig_add_column`):
`item_evento.custo_unitario DECIMAL(10,2) NULL` — custo unitário vigente na venda, copiado de
`tbl_produto.custo_unitario` (010). NULL = sem custo confiável. **Sem backfill**: vendas antigas ficam NULL.

**Atualizado:** `script_create_database.sql` — coluna no `CREATE TABLE item_evento`, depois de `id_promocao` (mesma
posição que o `ADD COLUMN` da 020 gera). CRLF e final sem newline mantidos. Seed: os `INSERT` de exemplo em
`item_evento` só informam evento, produto e quantidade e a seção 9 não toca custo, então as vendas de exemplo ficam
com custo NULL, igual ao banco migrado. Nenhuma outra tabela alterada.

**Fora (não pedido nesta tarefa):** `CHECK (custo_unitario IS NULL OR custo_unitario >= 0)` (como o
`chk_produto_custo` da 010), cenário de aceite, linha da 020 no `README.md`/`CLAUDE.md` e em
`scripts/aplicar-migrations.ps1`. Nada aplicado no banco; nenhum SQL executado.

**Para o back:** ao gravar o item, copiar `tbl_produto.custo_unitario` (NULL se o produto não tiver custo). Lucro
bruto = soma de `subtotal_item − quantidade × custo_unitario` só dos itens com custo; mostrar a cobertura (itens ou
receita sem custo) para não apresentar lucro de vendas sem custo. Combo/dose: definir no back de onde vem o custo.

**Commit sugerido:** `feat(migrations): adiciona custo unitário gravado no item da venda`

## Tarefa 14 — 020 no script de aplicação (2026-12-06)

- `scripts/aplicar-migrations.ps1`: `migrations\020_custo_unitario_item_evento.sql` no fim da lista (depois da 019);
  cabeçalho "011 a 020". A 020 não tem cenário de aceite, então a lista de cenários não mudou.
- `README.md`: "011 a 019" → "011 a 020" (tabela de arquivos, título e texto da seção do script).
- A menção "011 a 019" da Tarefa 12 ficou como está: é registro histórico do que foi feito naquela tarefa.
- Sintaxe do .ps1 não validada (só um item novo na lista); nada executado.
- Commit sugerido: `chore(scripts): inclui a migration 020 no script de aplicação`

## Tarefa 15 — Imagem inválida do seed (021) e cenários 016/018 independentes de dados novos (2026-12-06)

**1. Seed da imagem**
- `script_create_database.sql`: "Cerveja Amstel Latão" passa de `'amstel_latao.png'` para `NULL` (não é URL e o front
  rejeita). Só essa linha mudou; CRLF mantido. Nenhuma migration nem cenário inseria esse valor (só os backups locais,
  que não são versionados).
- **Criado:** `migrations/021_limpa_imagem_invalida_amstel.sql`: `UPDATE tbl_produto SET imagem = NULL WHERE imagem =
  'amstel_latao.png'`. Idempotente (na 2ª vez não acha linha). O trigger `trg_produto_historico_preco_bu` não grava
  histórico (preço não muda); `versao` não é incrementada (UPDATE direto no banco).
- `scripts/aplicar-migrations.ps1` e `README.md`: "011 a 020" → "011 a 021", 021 no fim da lista e item 15 em
  "Banco já existente". A 021 não tem cenário de aceite.
- Fora (não pedido): as demais imagens do seed (`heineken_ln.png`, `coca_lata.png` etc.) também não são URL; linha
  da 021 no `CLAUDE.md`.

**2. Cenários 016 e 018 independentes de dados novos**
- Corte capturado no início do arquivo: `MAX(id_evento)` e `MAX(id_caixa)`. Contagens e impressões digitais olham só
  para eventos/itens/caixas até o corte.
- `cenarios_aceite_migration_016.sql`: contagem de eventos não `VENDA` com caixa e pagamento limitada ao corte;
  checksum das colunas antigas da `vw_caixa_resumo` limitado aos caixas até o corte. Com a 016 já aplicada a contagem
  continua sem efeito (o estado anterior à 016 não existe mais) e a prova é a idempotência + checksum.
- `cenarios_aceite_migration_018.sql`: violações de subtotal, checksum de números (view, vendas, itens) e número de
  itens limitados ao corte. "Vendas antigas: nenhum item ganhou preço cheio, desconto ou promoção" vale na 1ª
  aplicação (itens até o corte); com a 018 já aplicada, cenário novo prova que reaplicar não altera `preco_cheio`,
  `desconto_promocao` e `id_promocao` dos itens até o corte (procedure `adega_t_checksum_promocao_itens`, SQL dinâmico).
- PARTE 2 (regras de negócio, com `ROLLBACK`) e os demais cenários não mudaram.
- **Validação:** não executado em banco (sem acesso ao MySQL nesta sessão); validado por leitura (ver resposta da
  tarefa). Rodar `.\scripts\aplicar-migrations.ps1` num banco de desenvolvimento com dados.

**Commits sugeridos:**
- `fix(database): remove imagem inválida do seed da Amstel (migration 021)`
- `test(validacao): limita cenários da 016 e da 018 aos dados anteriores à migration`

## Tarefa 16 — Cenário 016 em base com uso: cenários "Dados" viram N/A (2026-12-06)

**Causa (confirmada por leitura, não executada):** `scripts/aplicar-migrations.ps1` aplica 011 a 021 (view na versão
da 016) e depois roda os cenários em ordem. `cenarios_aceite_caixa_passo2.sql` reaplica a 011 e
`cenarios_aceite_devolucao_parcial.sql` reaplica a 012, e as duas fazem `CREATE OR REPLACE VIEW vw_caixa_resumo` sem
as colunas da 016. Quando o cenário 016 começa, o teste "016 já aplicada" dá falso. A view da 012 soma em
`recebimentos_dinheiro`/`recebimentos_eletronicos` todo evento com caixa e pagamento, de qualquer tipo. A da 016 só
soma VENDA. Com um `RECEBIMENTO` em caixa com pagamento na base (no backup de 2026-12-06: evento 48, caixa 19,
R$ 50), a contagem dá > 0 e o checksum das colunas antigas muda. O corte por id da Tarefa 15 não resolve, porque o
evento é anterior ao início do arquivo.

**Correção em `validacao/cenarios_aceite_migration_016.sql`:**
- A contagem de eventos não VENDA com caixa e pagamento é feita na base inteira, sem corte por id, antes de aplicar
  a 016. O teste "016 já aplicada" e o corte por `id_evento` da Tarefa 15 saíram.
- Se a contagem for > 0, "Dados: nenhum evento não VENDA com caixa e pagamento antes da 016" e "Dados atuais: colunas
  antigas da view idênticas antes e depois da 016" registram
  `PASS (N/A: base já tem RECEBIMENTO em caixa; validado em base limpa)` (procedure `adega_t_igual_ou_na`). Se for 0,
  os dois valem como antes.
- Valem SEMPRE: pré-requisito da 012, idempotência (2 execuções), schema da view (nomes e posições) e a PARTE 2 inteira.
- `resultado` passou para `VARCHAR(120)`. O resumo conta `resultado NOT LIKE 'PASS%'`, para o N/A não virar falha. O
  `.ps1` continua procurando "PASSARAM" e nenhum `FAIL`.
- O corte por `id_caixa` no checksum (Tarefa 15) ficou. Cabeçalho do arquivo e linha do cenário no `README.md`
  atualizados.

**Commit sugerido:** `test(validacao): trata como N/A os cenários de dados da 016 em base com recebimento em caixa`
