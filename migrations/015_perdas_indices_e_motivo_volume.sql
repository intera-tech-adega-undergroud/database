-- 015. Consulta de perdas e motivo/autor obrigatórios no ml || Monólito (back-end)  [itens 7 e 12]
-- Índices (consulta de perdas, amostras e ajustes por período, e garrafa aberta por produto):
--   movimento_volume   -> idx_movimento_volume_tipo_criado (tipo, criado_em)
--   movimento_estoque  -> idx_movimento_estoque_tipo_criado (tipo, criado_em)
--   tbl_unidade_bebida -> idx_unidade_produto_status (id_produto, status): a busca da garrafa ABERTO com
--                         FOR UPDATE deixa de percorrer e travar as garrafas esgotadas do produto.
--                         O índice automático da FK fk_unidade_produto (só id_produto) fica redundante e o
--                         MySQL pode removê-lo sozinho; a FK passa a usar o índice novo.
-- CHECK chk_movimento_volume_responsavel: PERDA, AMOSTRA e AJUSTE exigem id_funcionario e motivo não vazio.
--   Só entra se nenhuma linha atual violar a regra (senão mostra AVISO e segue; corrija e execute de novo).
--   Linhas que violariam (rode antes, só SELECT):
--     SELECT COUNT(*) FROM movimento_volume
--     WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE')
--       AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0);
--   O back-end atual não grava movimento_volume: nada dele quebra. O código do item 7 precisa enviar
--   funcionário e motivo nesses três tipos.
-- Fora desta migration (decisão do desenvolvedor): CHECK de datas da garrafa, coerência do desconto,
-- desconto por item e histórico de custo.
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


-- Índices de consulta de perdas e da garrafa aberta.
CALL adega_mig_add_index('movimento_volume', 'idx_movimento_volume_tipo_criado', 'tipo, criado_em');
CALL adega_mig_add_index('movimento_estoque', 'idx_movimento_estoque_tipo_criado', 'tipo, criado_em');
CALL adega_mig_add_index('tbl_unidade_bebida', 'idx_unidade_produto_status', 'id_produto, status');

-- PERDA, AMOSTRA e AJUSTE: autor e motivo obrigatórios. "motivo IS NOT NULL" é necessário: com motivo NULL,
-- CHAR_LENGTH(TRIM(motivo)) dá NULL e um CHECK com resultado NULL deixaria a linha passar.
CALL adega_mig_add_check_if_clean('movimento_volume', 'chk_movimento_volume_responsavel',
    'tipo NOT IN (''PERDA'',''AMOSTRA'',''AJUSTE'')
     OR (id_funcionario IS NOT NULL AND motivo IS NOT NULL AND CHAR_LENGTH(TRIM(motivo)) > 0)',
    'tipo IN (''PERDA'',''AMOSTRA'',''AJUSTE'')
     AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0)');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_index$$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DELIMITER ;
