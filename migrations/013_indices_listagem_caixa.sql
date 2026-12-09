-- 013. Índices da listagem paginada de caixas || Monólito (back-end)
-- Filtros opcionais: status, período de abertura (aberto_em) e responsável; ordenação recomendada:
-- aberto_em DESC, id_caixa DESC (cursor pelo par). Os índices da 006 já cobrem:
--   status (+ período)          -> idx_caixa_status (status, aberto_em)
--   responsável (+ status)      -> idx_caixa_responsavel (id_funcionario_responsavel, status)
-- Faltavam:
--   sem filtro / só período     -> idx_caixa_aberto (aberto_em)
--   responsável + período       -> idx_caixa_responsavel_aberto (id_funcionario_responsavel, aberto_em)
-- No InnoDB todo índice secundário termina na chave primária, então (aberto_em) já ordena por (aberto_em, id_caixa).
-- Só cria índices: não muda colunas nem dados; o back-end atual não é afetado.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliar de idempotência (criado e removido dentro deste script; nada fica no banco).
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

DELIMITER ;


CALL adega_mig_add_index('caixa', 'idx_caixa_aberto', 'aberto_em');
CALL adega_mig_add_index('caixa', 'idx_caixa_responsavel_aberto', 'id_funcionario_responsavel, aberto_em');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_index$$
DELIMITER ;
