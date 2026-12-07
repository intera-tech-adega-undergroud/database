-- 022. Composição de drink com ml por ingrediente || Monólito (back-end)  [Composição de Drink, Etapa 1]
-- tbl_combo.quantidade_ml INT NULL e evento_combo_item.quantidade_ml INT NULL:
--   linha em ml        -> "1 porção de quantidade_ml ml" (quantidade_produto / quantidade_por_combo = 1);
--                         ml total baixado = quantidade_ml x quantidade_total.
--   linha em unidades  -> quantidade_ml NULL (como hoje).
-- CHECKs: chk_combo_ml (quantidade_ml IS NULL OR (quantidade_ml > 0 AND quantidade_produto = 1)) e
--         chk_evento_combo_item_ml (quantidade_ml IS NULL OR (quantidade_ml > 0 AND quantidade_por_combo = 1)).
-- Sem backfill: combos e vendas existentes ficam com quantidade_ml NULL (continuam em unidades).
-- Colunas NULL: o back-end atual (ddl-auto=validate) continua subindo sem mapeá-las.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliares de idempotência (criados e removidos dentro deste script; nada fica no banco).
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

-- CHECK que só entra se nenhuma linha atual o violar (p_violation = condição das linhas ruins).
-- Colunas recém-criadas estão NULL, então não há violação; o teste fica pela uniformidade com a 017.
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


-- Composição cadastrada (tbl_combo).
CALL adega_mig_add_column('tbl_combo', 'quantidade_ml', 'INT NULL');
CALL adega_mig_add_check_if_clean('tbl_combo', 'chk_combo_ml',
    'quantidade_ml IS NULL OR (quantidade_ml > 0 AND quantidade_produto = 1)',
    'quantidade_ml IS NOT NULL AND (quantidade_ml <= 0 OR quantidade_produto <> 1)');

-- Composição gravada na venda (evento_combo_item, 019).
CALL adega_mig_add_column('evento_combo_item', 'quantidade_ml', 'INT NULL');
CALL adega_mig_add_check_if_clean('evento_combo_item', 'chk_evento_combo_item_ml',
    'quantidade_ml IS NULL OR (quantidade_ml > 0 AND quantidade_por_combo = 1)',
    'quantidade_ml IS NOT NULL AND (quantidade_ml <= 0 OR quantidade_por_combo <> 1)');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_column$$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DELIMITER ;
