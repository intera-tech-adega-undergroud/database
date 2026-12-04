-- 011. Caixa: movimentações e cancelamento de venda || Monólito (back-end)  [passo 2 do caixa]
-- - tbl_evento: venda cancelada exige data, autor e motivo; venda concluída não tem dados de cancelamento.
-- - movimento_caixa: motivo não vazio; DEVOLUCAO_DINHEIRO sempre ligada a uma venda (e só ela).  [D-A]
-- - movimento_volume: tipo CANCELAMENTO devolve à garrafa o ml de dose cancelada
--   (ml_delta > 0, com venda).  [D-B]  O enum Java TipoMovimentoVolume precisa ganhar CANCELAMENTO.
-- - vw_caixa_resumo: nova coluna recebimentos_eletronicos_cancelados (Pix/cartão de vendas canceladas);
--   a fórmula do esperado em dinheiro NÃO muda.  [D-C]
-- CHECKs que podem colidir com dados existentes só entram se nenhuma linha violar (senão mostra AVISO).
-- O back-end atual não cancela vendas nem grava movimento_caixa: nada dele quebra com estas regras.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliares de idempotência (criados e removidos dentro deste script; nada fica no banco).
-- ---------------------------------------------------------------------------
DELIMITER $$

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

-- Acrescenta um valor a uma coluna ENUM se ele ainda não estiver no tipo (p_definition = definição completa).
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

-- L2: motivo da movimentação de caixa não pode ser vazio.
CALL adega_mig_add_check_if_clean('movimento_caixa', 'chk_movimento_caixa_motivo',
    'CHAR_LENGTH(TRIM(motivo)) > 0',
    'CHAR_LENGTH(TRIM(motivo)) = 0');

-- L3 / D-A: devolução em dinheiro sempre tem venda; sangria e entrada adicional nunca têm.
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

-- L5 / D-C: Pix/cartão de venda cancelada separado no resumo (coluna nova no fim; o resto não muda).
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
