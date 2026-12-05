-- Cenários de aceite da migration 019: composição do combo gravada na venda (evento_combo_item).
--
-- PRÉ-REQUISITO: migration 017 aplicada (CHECKs de tbl_combo), recomendada antes desta.
-- ATENÇÃO: a PARTE 1 APLICA a migration 019 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 019 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_019.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionário 2, produtos 1 e 4 e o combo 12 (componentes 5, 6
-- e 9) dos dados de exemplo.
USE adega_underground;
SET NAMES utf8mb4;
SET SESSION group_concat_max_len = 1000000;

DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
CREATE TEMPORARY TABLE adega_t_resultado (cenario VARCHAR(120), resultado VARCHAR(60)) ENGINE=MEMORY;

DELIMITER $$
DROP PROCEDURE IF EXISTS adega_t_igual$$
CREATE PROCEDURE adega_t_igual(IN p_nome VARCHAR(120), IN p_esperado DECIMAL(12,2), IN p_obtido DECIMAL(12,2))
BEGIN
    INSERT INTO adega_t_resultado VALUES (p_nome, IF(p_esperado <=> p_obtido, 'PASS', CONCAT('FAIL (obtido=', IFNULL(p_obtido,'NULL'), ')')));
END$$

DROP PROCEDURE IF EXISTS adega_t_rejeita$$
CREATE PROCEDURE adega_t_rejeita(IN p_nome VARCHAR(120), IN p_sql TEXT)
BEGIN
    DECLARE v_rejeitou INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_rejeitou = 1;
    SET @adega_t_sql = p_sql;
    PREPARE adega_t_stmt FROM @adega_t_sql;
    EXECUTE adega_t_stmt;
    DEALLOCATE PREPARE adega_t_stmt;
    INSERT INTO adega_t_resultado VALUES (p_nome, IF(v_rejeitou = 1, 'PASS', 'FAIL (era para ser rejeitado)'));
END$$

DROP PROCEDURE IF EXISTS adega_t_aceita$$
CREATE PROCEDURE adega_t_aceita(IN p_nome VARCHAR(120), IN p_sql TEXT)
BEGIN
    DECLARE v_erro INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_erro = 1;
    SET @adega_t_sql = p_sql;
    PREPARE adega_t_stmt FROM @adega_t_sql;
    EXECUTE adega_t_stmt;
    DEALLOCATE PREPARE adega_t_stmt;
    INSERT INTO adega_t_resultado VALUES (p_nome, IF(v_erro = 0, 'PASS', 'FAIL (era para ser aceito)'));
END$$

-- Impressão digital das vendas, itens e baixas de estoque (a 019 não pode mexer em nada disso).
DROP PROCEDURE IF EXISTS adega_t_checksum_vendas$$
CREATE PROCEDURE adega_t_checksum_vendas(OUT p_md5 CHAR(32))
BEGIN
    SELECT MD5(CONCAT_WS('#',
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_evento, tipo, status, IFNULL(subtotal,'N'), desconto_valor,
                IFNULL(total,'N')) ORDER BY id_evento SEPARATOR ';'), '') FROM tbl_evento),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_evento, id_produto, quantidade, IFNULL(preco_unitario,'N'),
                IFNULL(subtotal_item,'N')) ORDER BY id_evento, id_produto SEPARATOR ';'), '') FROM item_evento),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_movimento_estoque, id_produto, tipo, quantidade_delta,
                saldo_posterior) ORDER BY id_movimento_estoque SEPARATOR ';'), '') FROM movimento_estoque),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto)
                ORDER BY tbl_produto_id_combo, tbl_produto_id_produto SEPARATOR ';'), '') FROM tbl_combo)))
      INTO p_md5;
END$$
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 017 aplicada (chk_combo_quantidade)', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_combo' AND CONSTRAINT_NAME = 'chk_combo_quantidade'));
CALL adega_t_igual('Dados: combo 12 tem os componentes 5, 6 e 9 (dados de exemplo)', 3,
    (SELECT COUNT(*) FROM tbl_combo WHERE tbl_produto_id_combo = 12 AND tbl_produto_id_produto IN (5, 6, 9)));

CALL adega_t_checksum_vendas(@adega_t_antes);

DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(COLUMN_NAME, '':'', COLUMN_TYPE, '':'', IS_NULLABLE) ORDER BY ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''evento_combo_item''),
    (SELECT GROUP_CONCAT(CONCAT(INDEX_NAME, '':'', SEQ_IN_INDEX, '':'', COLUMN_NAME)
                         ORDER BY INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''evento_combo_item''),
    (SELECT GROUP_CONCAT(CONCAT(CONSTRAINT_NAME, '':'', CONSTRAINT_TYPE) ORDER BY CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = ''evento_combo_item'')))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 019 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/019_composicao_combo_na_venda.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/019_composicao_combo_na_venda.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 019 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));

CALL adega_t_checksum_vendas(@adega_t_depois);
CALL adega_t_igual('Vendas antigas: vendas, itens, estoque e tbl_combo idênticos antes e depois', 1,
    @adega_t_antes = @adega_t_depois);
CALL adega_t_igual('Sem backfill: venda de combo de exemplo (evento 4) continua sem composição', 0,
    (SELECT COUNT(*) FROM evento_combo_item WHERE id_evento = 4));
CALL adega_t_igual('Schema: PK (id_evento, id_combo, id_componente), também serve como índice por evento', 3,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item' AND INDEX_NAME = 'PRIMARY'
       AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'id_evento') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'id_combo')
         OR (SEQ_IN_INDEX = 3 AND COLUMN_NAME = 'id_componente'))));
CALL adega_t_igual('Schema: idx_evento_combo_item_componente (id_componente)', 1,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item'
       AND INDEX_NAME = 'idx_evento_combo_item_componente' AND SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'id_componente'));
CALL adega_t_igual('Schema: FKs para item_evento (composta) e tbl_produto', 2,
    (SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item'
       AND ((CONSTRAINT_NAME = 'fk_evento_combo_item_item' AND REFERENCED_TABLE_NAME = 'item_evento')
         OR (CONSTRAINT_NAME = 'fk_evento_combo_item_componente' AND REFERENCED_TABLE_NAME = 'tbl_produto'))));
CALL adega_t_igual('Schema: CHECKs de quantidade e sem auto-referência existem', 2,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item' AND CONSTRAINT_TYPE = 'CHECK'
       AND CONSTRAINT_NAME IN ('chk_evento_combo_item_quantidade', 'chk_evento_combo_item_sem_auto_referencia')));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

-- Venda: 2 combos 12 (R$ 160,00 cada) + 1 produto 4 (não combo).
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total)
VALUES ('VENDA', 'PIX', 1, 2, 2, 365.00, 0, 365.00);
SET @venda = LAST_INSERT_ID();
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES (@venda, 12, 2, 160.00, 320.00);
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES (@venda, 4, 1, 45.00, 45.00);

SET @ec = CONCAT('INSERT INTO evento_combo_item (id_evento,id_combo,id_componente,quantidade_por_combo,quantidade_total) VALUES (', @venda, ',');

CALL adega_t_rejeita('Composição: combo que não é item da venda é rejeitado (FK composta)',
    CONCAT(@ec, '1,5,1,2)'));
CALL adega_t_rejeita('Composição: venda inexistente é rejeitada (FK composta)',
    'INSERT INTO evento_combo_item (id_evento,id_combo,id_componente,quantidade_por_combo,quantidade_total) VALUES (999999,12,5,1,2)');
CALL adega_t_rejeita('Composição: componente inexistente é rejeitado (FK)',
    CONCAT(@ec, '12,999999,1,2)'));
CALL adega_t_rejeita('Composição: quantidade por combo 0 é rejeitada',
    CONCAT(@ec, '12,5,0,0)'));
CALL adega_t_rejeita('Composição: quantidade por combo negativa é rejeitada',
    CONCAT(@ec, '12,5,-1,2)'));
CALL adega_t_rejeita('Composição: quantidade total 0 é rejeitada',
    CONCAT(@ec, '12,5,1,0)'));
CALL adega_t_rejeita('Composição: quantidade total que não é múltiplo da quantidade por combo é rejeitada',
    CONCAT(@ec, '12,6,5,7)'));
CALL adega_t_rejeita('Composição: combo como componente de si mesmo é rejeitado',
    CONCAT(@ec, '12,12,1,2)'));

-- Fotografia da tbl_combo no momento da venda (o que o serviço vai gravar).
CALL adega_t_aceita('Composição: fotografia do combo 12 x 2 é aceita (3 componentes)',
    CONCAT('INSERT INTO evento_combo_item (id_evento,id_combo,id_componente,quantidade_por_combo,quantidade_total) ',
           'SELECT ', @venda, ', c.tbl_produto_id_combo, c.tbl_produto_id_produto, c.quantidade_produto, c.quantidade_produto * 2 ',
           'FROM tbl_combo c WHERE c.tbl_produto_id_combo = 12'));
CALL adega_t_rejeita('Composição: mesmo componente duas vezes para o mesmo combo na venda é rejeitado (PK)',
    CONCAT(@ec, '12,5,1,2)'));

SELECT SUM(quantidade_produto) * 2 INTO @esperado_total FROM tbl_combo WHERE tbl_produto_id_combo = 12;
CALL adega_t_igual('Consulta: unidades baixadas pelos combos da venda = soma da fotografia', @esperado_total,
    (SELECT SUM(quantidade_total) FROM evento_combo_item WHERE id_evento = @venda));
CALL adega_t_igual('Consulta: componente 6 na venda = 5 por combo x 2 = 10', 10,
    (SELECT quantidade_total FROM evento_combo_item WHERE id_evento = @venda AND id_combo = 12 AND id_componente = 6));

-- O combo muda depois da venda: a composição gravada na venda não muda.
UPDATE tbl_combo SET quantidade_produto = 3 WHERE tbl_produto_id_combo = 12 AND tbl_produto_id_produto = 6;
CALL adega_t_igual('Histórico: mudar o combo depois não altera a composição gravada (5 por combo)', 5,
    (SELECT quantidade_por_combo FROM evento_combo_item WHERE id_evento = @venda AND id_combo = 12 AND id_componente = 6));

CALL adega_t_rejeita('Item do combo com composição gravada não pode ser apagado (FK)',
    CONCAT('DELETE FROM item_evento WHERE id_evento = ', @venda, ' AND id_produto = 12'));
CALL adega_t_aceita('Item fora de combo continua podendo ser apagado',
    CONCAT('DELETE FROM item_evento WHERE id_evento = ', @venda, ' AND id_produto = 4'));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP PROCEDURE IF EXISTS adega_t_checksum_vendas;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
