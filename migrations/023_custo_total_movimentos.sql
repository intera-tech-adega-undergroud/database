-- 023. Custo total (R$) dos movimentos de estoque e de volume || Monólito (back-end)  [valor das perdas em R$, Etapa 1]
-- movimento_estoque.custo_total e movimento_volume.custo_total DECIMAL(12,2) NULL.
-- Regra de negócio (aplicada pelo serviço, não pelo banco):
--   custo_total = valor em R$ do que saiu do estoque, CONGELADO no momento do movimento (não muda se o custo do
--   produto mudar depois). SÓ é preenchido nos tipos PERDA e AMOSTRA.
--   NULL = sem custo confiável (produto sem custo cadastrado) e NULL em todos os outros tipos.
-- CHECKs: chk_movimento_estoque_custo e chk_movimento_volume_custo (custo_total IS NULL OR custo_total >= 0).
-- Sem backfill: movimentos antigos ficam com custo_total NULL.
-- Índice para somar por período e tipo: já coberto pela migration 015 nas duas tabelas
-- (idx_movimento_volume_tipo_criado e idx_movimento_estoque_tipo_criado, ambos (tipo, criado_em)); nada a criar.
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
-- Colunas recém-criadas estão NULL, então não há violação; o teste fica pela uniformidade com a 017 e a 022.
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


-- Movimento de estoque em unidades.
CALL adega_mig_add_column('movimento_estoque', 'custo_total', 'DECIMAL(12,2) NULL');
CALL adega_mig_add_check_if_clean('movimento_estoque', 'chk_movimento_estoque_custo',
    'custo_total IS NULL OR custo_total >= 0',
    'custo_total < 0');

-- Movimento de volume (ml) por garrafa.
CALL adega_mig_add_column('movimento_volume', 'custo_total', 'DECIMAL(12,2) NULL');
CALL adega_mig_add_check_if_clean('movimento_volume', 'chk_movimento_volume_custo',
    'custo_total IS NULL OR custo_total >= 0',
    'custo_total < 0');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_column$$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DELIMITER ;
