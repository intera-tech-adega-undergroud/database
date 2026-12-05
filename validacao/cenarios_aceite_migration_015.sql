-- Cenários de aceite da migration 015: índices de consulta de perdas (movimento_volume, movimento_estoque),
-- índice da garrafa aberta por produto (tbl_unidade_bebida) e CHECK de autor/motivo em PERDA, AMOSTRA e AJUSTE.
--
-- PRÉ-REQUISITO: migration 011 já aplicada (tipo CANCELAMENTO em movimento_volume).
-- ATENÇÃO: a PARTE 1 APLICA a migration 015 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 015 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_015.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 1 e 2 e produto 5 dos dados de exemplo.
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
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 011 aplicada (movimento_volume.tipo tem CANCELAMENTO)', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_volume' AND COLUMN_NAME = 'tipo'
       AND COLUMN_TYPE LIKE '%''CANCELAMENTO''%'));

-- Contagem ANTES da 015: linhas atuais que violariam o CHECK novo. Se não for 0, a 015 mostra AVISO,
-- não cria o CHECK e o cenário "CHECK existe" abaixo falha.
CALL adega_t_igual('Dados: nenhuma PERDA/AMOSTRA/AJUSTE atual sem autor ou motivo', 0,
    (SELECT COUNT(*) FROM movimento_volume
     WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE')
       AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0)));

-- Assinatura do schema tocado pela 015: índices e CHECKs das três tabelas.
-- (Na 1ª execução o MySQL pode remover o índice automático da FK fk_unidade_produto; por isso a assinatura
-- é tirada só depois de cada execução e comparada entre elas.)
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', INDEX_NAME, '':'', SEQ_IN_INDEX, '':'', COLUMN_NAME)
                         ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME IN (''movimento_volume'', ''movimento_estoque'', ''tbl_unidade_bebida'')),
    (SELECT GROUP_CONCAT(CONCAT(cc.CONSTRAINT_NAME, ''='', cc.CHECK_CLAUSE) ORDER BY cc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.CHECK_CONSTRAINTS cc
     JOIN information_schema.TABLE_CONSTRAINTS tc
       ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
     WHERE cc.CONSTRAINT_SCHEMA = DATABASE()
       AND tc.TABLE_NAME IN (''movimento_volume'', ''movimento_estoque'', ''tbl_unidade_bebida''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 015 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/015_perdas_indices_e_motivo_volume.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/015_perdas_indices_e_motivo_volume.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 015 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));
CALL adega_t_igual('Schema: índices novos com as colunas na ordem certa (3 índices x 2 colunas)', 6,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND ((TABLE_NAME = 'movimento_volume'   AND INDEX_NAME = 'idx_movimento_volume_tipo_criado'
             AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'tipo') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'criado_em')))
         OR (TABLE_NAME = 'movimento_estoque'  AND INDEX_NAME = 'idx_movimento_estoque_tipo_criado'
             AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'tipo') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'criado_em')))
         OR (TABLE_NAME = 'tbl_unidade_bebida' AND INDEX_NAME = 'idx_unidade_produto_status'
             AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'id_produto') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'status'))))));
CALL adega_t_igual('Schema: CHECK chk_movimento_volume_responsavel existe', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_volume'
       AND CONSTRAINT_TYPE = 'CHECK' AND CONSTRAINT_NAME = 'chk_movimento_volume_responsavel'));
CALL adega_t_igual('Schema: FK fk_unidade_produto continua existindo', 1,
    (SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_unidade_bebida'
       AND CONSTRAINT_NAME = 'fk_unidade_produto'));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

INSERT INTO tbl_unidade_bebida (ml_inicial, ml_atual, status, id_produto, aberta_em) VALUES (1000, 1000, 'ABERTO', 5, NOW());
SET @garrafa = LAST_INSERT_ID();
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total)
VALUES ('VENDA', 'PIX', 1, 2, 2, 20.00, 0, 20.00);
SET @venda = LAST_INSERT_ID();

SET @mv = 'INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_evento,id_funcionario,motivo) VALUES (';

-- ===== PERDA, AMOSTRA e AJUSTE: autor e motivo obrigatórios =====
CALL adega_t_rejeita('Volume: PERDA sem funcionário é rejeitada',
    CONCAT(@mv, @garrafa, ',''PERDA'',-40,1000,960,NULL,NULL,''Garrafa caiu'')'));
CALL adega_t_rejeita('Volume: PERDA sem motivo (NULL) é rejeitada',
    CONCAT(@mv, @garrafa, ',''PERDA'',-40,1000,960,NULL,1,NULL)'));
CALL adega_t_rejeita('Volume: PERDA com motivo vazio é rejeitada',
    CONCAT(@mv, @garrafa, ',''PERDA'',-40,1000,960,NULL,1,'''')'));
CALL adega_t_rejeita('Volume: PERDA com motivo só de espaços é rejeitada',
    CONCAT(@mv, @garrafa, ',''PERDA'',-40,1000,960,NULL,1,''   '')'));
CALL adega_t_rejeita('Volume: AMOSTRA sem funcionário é rejeitada',
    CONCAT(@mv, @garrafa, ',''AMOSTRA'',-30,1000,970,NULL,NULL,''Degustação'')'));
CALL adega_t_rejeita('Volume: AMOSTRA sem motivo é rejeitada',
    CONCAT(@mv, @garrafa, ',''AMOSTRA'',-30,1000,970,NULL,2,NULL)'));
CALL adega_t_rejeita('Volume: AJUSTE sem funcionário é rejeitado',
    CONCAT(@mv, @garrafa, ',''AJUSTE'',-10,1000,990,NULL,NULL,''Conferência'')'));
CALL adega_t_rejeita('Volume: AJUSTE sem motivo é rejeitado',
    CONCAT(@mv, @garrafa, ',''AJUSTE'',10,990,1000,NULL,1,NULL)'));
CALL adega_t_aceita('Volume: PERDA de 40 ml com funcionário e motivo é aceita',
    CONCAT(@mv, @garrafa, ',''PERDA'',-40,1000,960,NULL,1,''Garrafa caiu'')'));
CALL adega_t_aceita('Volume: AMOSTRA de 30 ml com funcionário e motivo é aceita',
    CONCAT(@mv, @garrafa, ',''AMOSTRA'',-30,960,930,NULL,2,''Degustação para cliente'')'));
CALL adega_t_aceita('Volume: AJUSTE com funcionário e motivo é aceito',
    CONCAT(@mv, @garrafa, ',''AJUSTE'',-10,930,920,NULL,1,''Conferência de ml'')'));

-- ===== Tipos fora da regra continuam sem autor/motivo obrigatórios =====
CALL adega_t_aceita('Volume: ABERTURA sem funcionário e sem motivo continua aceita',
    CONCAT(@mv, @garrafa, ',''ABERTURA'',0,920,920,NULL,NULL,NULL)'));
CALL adega_t_aceita('Volume: VENDA sem motivo continua aceita',
    CONCAT(@mv, @garrafa, ',''VENDA'',-50,920,870,', @venda, ',2,NULL)'));
CALL adega_t_aceita('Volume: CANCELAMENTO sem motivo continua aceito',
    CONCAT(@mv, @garrafa, ',''CANCELAMENTO'',50,870,920,', @venda, ',1,NULL)'));

-- ===== Consulta de perdas por período (a que usa idx_movimento_volume_tipo_criado) =====
CALL adega_t_igual('Perdas: ml perdido hoje na garrafa do teste (intervalo semiaberto)', -40,
    (SELECT SUM(ml_delta) FROM movimento_volume
     WHERE tipo = 'PERDA' AND criado_em >= CURDATE() AND criado_em < CURDATE() + INTERVAL 1 DAY
       AND id_unidade_bebida = @garrafa));
CALL adega_t_igual('Garrafa aberta: 1 garrafa ABERTO do produto 5 criada no teste', 1,
    (SELECT COUNT(*) FROM tbl_unidade_bebida
     WHERE id_produto = 5 AND status = 'ABERTO' AND id_unidade_bebida = @garrafa));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
