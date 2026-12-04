-- 014. Índices do dashboard (item 12) || Monólito (back-end)
-- O dashboard agrega vendas, itens, pagamentos e devoluções por período e por caixa e lista produtos para
-- reposição. Índices que já atendem (migrations 004, 006, 010, 012 e FKs):
--   vendas por período           -> idx_evento_tipo_status_data (tipo, status, data_hora_evento)
--   vendas por caixa             -> idx_evento_caixa (id_caixa)
--   itens da venda               -> PK de item_evento (id_evento, id_produto); por produto: índice da FK fk_item_produto
--   pagamentos da venda          -> idx_evento_pagamento_evento (id_evento)
--   devoluções por caixa         -> idx_devolucao_caixa (id_caixa, criado_em)
--   itens da devolução           -> idx_devolucao_item_devolucao (id_devolucao)
-- Faltava:
--   devoluções só por período    -> idx_devolucao_criado (criado_em)
-- tbl_produto (reposição: qtd_unidade <= qtd_minimo) fica sem índice de propósito: comparação entre duas
-- colunas não usa índice B-tree comum e a tabela é pequena (ver ANDAMENTO.md, Tarefa 5).
-- Só cria índice: não muda colunas nem dados; o back-end atual não é afetado.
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


CALL adega_mig_add_index('devolucao', 'idx_devolucao_criado', 'criado_em');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_index$$
DELIMITER ;
