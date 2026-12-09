-- 017. Endurecimento de estoque, combo e índices de consulta || Monólito (back-end)  [itens 15, 18 e 21]
-- Índices:
--   movimento_estoque -> idx_movimento_estoque_criado (criado_em): histórico de estoque só por período (D-S).
--   movimento_estoque -> idx_movimento_estoque_funcionario_criado (id_funcionario, criado_em): por responsável
--                        e período. O índice automático da FK fk_movimento_estoque_funcionario fica redundante e
--                        o MySQL pode removê-lo sozinho; a FK passa a usar o novo.
--   tbl_evento        -> idx_evento_cliente_data (tbl_cliente_id_cliente, data_hora_evento): extrato do cliente
--                        (vendas fiado e recebimentos por data). Mesmo comportamento com a FK fk_evento_cliente.
-- CHECKs (cada um só entra se nenhuma linha atual violar; senão mostra AVISO e segue):
--   chk_movimento_estoque_responsavel: PERDA, AMOSTRA e AJUSTE exigem id_funcionario e motivo não vazio
--     (mesma regra de chk_movimento_volume_responsavel, migration 015).
--   chk_combo_quantidade: quantidade_produto > 0.
--   chk_combo_sem_auto_referencia: o combo não pode ser componente de si mesmo.
--   Linhas que violariam (rode antes, só SELECT):
--     SELECT COUNT(*) FROM movimento_estoque WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE')
--       AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0);
--     SELECT COUNT(*) FROM tbl_combo WHERE quantidade_produto <= 0;
--     SELECT COUNT(*) FROM tbl_combo WHERE tbl_produto_id_combo = tbl_produto_id_produto;
-- O back-end atual não grava PERDA/AMOSTRA/AJUSTE em movimento_estoque e não cadastra combo pela API: nada
-- dele quebra. Fora (regra do serviço): RECEBIMENTO com cliente obrigatório, RECEBIMENTO pago com FIADO,
-- componente de combo que seja outro COMBO.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliares de idempotência (criados e removidos dentro deste script; nada fica no banco).
-- ---------------------------------------------------------------------------
DELIMITER $$

DROP PROCEDURE IF EXISTS adega_mig_add_index$$
CREATE PROCEDURE adega_mig_add_index(IN p_table VARCHAR(64), IN p_index VARCHAR(64), IN p_columns VARCHAR(255))
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.STATISTICS
                   WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND INDEX_NAME = p_index) THEN
        SET @adega_sql = CONCAT('CREATE INDEX `', p_index, '` ON `', p_table, '` (', p_columns, ')');
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

-- CHECK que só entra se nenhuma linha atual o violar (p_violation = condição das linhas ruins).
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
                          ' linha(s) de ', p_table, ' violam a regra. Corrija os dados e execute de novo.') AS aviso;
        END IF;
    END IF;
END$$

DELIMITER ;


-- Índices de consulta do histórico de estoque e do extrato do cliente.
CALL adega_mig_add_index('movimento_estoque', 'idx_movimento_estoque_criado', 'criado_em');
CALL adega_mig_add_index('movimento_estoque', 'idx_movimento_estoque_funcionario_criado', 'id_funcionario, criado_em');
CALL adega_mig_add_index('tbl_evento', 'idx_evento_cliente_data', 'tbl_cliente_id_cliente, data_hora_evento');

-- PERDA, AMOSTRA e AJUSTE em unidades: autor e motivo obrigatórios. "motivo IS NOT NULL" é necessário: com
-- motivo NULL, CHAR_LENGTH(TRIM(motivo)) dá NULL e um CHECK com resultado NULL deixaria a linha passar.
CALL adega_mig_add_check_if_clean('movimento_estoque', 'chk_movimento_estoque_responsavel',
    'tipo NOT IN (''PERDA'',''AMOSTRA'',''AJUSTE'')
     OR (id_funcionario IS NOT NULL AND motivo IS NOT NULL AND CHAR_LENGTH(TRIM(motivo)) > 0)',
    'tipo IN (''PERDA'',''AMOSTRA'',''AJUSTE'')
     AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0)');

-- Composição do combo.
CALL adega_mig_add_check_if_clean('tbl_combo', 'chk_combo_quantidade',
    'quantidade_produto > 0',
    'quantidade_produto <= 0');
CALL adega_mig_add_check_if_clean('tbl_combo', 'chk_combo_sem_auto_referencia',
    'tbl_produto_id_combo <> tbl_produto_id_produto',
    'tbl_produto_id_combo = tbl_produto_id_produto');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_index$$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DELIMITER ;
