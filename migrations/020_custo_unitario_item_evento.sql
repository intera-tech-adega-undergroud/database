-- 020. Custo unitário gravado no item da venda || Monólito (back-end)  [item 12: lucro bruto estimado]
-- item_evento.custo_unitario DECIMAL(10,2) NULL: snapshot do custo unitário vigente no momento da venda
-- (copiado de tbl_produto.custo_unitario, criado na 010). NULL = sem custo confiável para aquele item; o lucro
-- bruto só considera itens com custo preenchido.
-- Sem backfill: vendas antigas ficam com custo NULL (o custo atual do produto não é o custo da época).
-- Coluna NULL: o back-end atual (ddl-auto=validate) continua subindo sem mapeá-la.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliar de idempotência (criado e removido dentro deste script; nada fica no banco).
-- ---------------------------------------------------------------------------
DELIMITER $$

DROP PROCEDURE IF EXISTS adega_mig_add_column$$
CREATE PROCEDURE adega_mig_add_column(IN p_table VARCHAR(64), IN p_column VARCHAR(64), IN p_definition TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS
                   WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND COLUMN_NAME = p_column) THEN
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD COLUMN `', p_column, '` ', p_definition);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

DELIMITER ;


CALL adega_mig_add_column('item_evento', 'custo_unitario', 'DECIMAL(10,2) NULL');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_column$$
DELIMITER ;
