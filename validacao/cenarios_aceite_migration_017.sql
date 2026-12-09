-- Cenários de aceite da migration 017: índices do histórico de estoque e do extrato do cliente, CHECK de autor e
-- motivo em PERDA/AMOSTRA/AJUSTE de movimento_estoque e CHECKs da composição do combo (tbl_combo).
--
-- PRÉ-REQUISITO: migration 012 já aplicada (DEVOLUCAO em movimento_estoque.tipo).
-- ATENÇÃO: a PARTE 1 APLICA a migration 017 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 017 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_017.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 1 e 2, cliente 2 e produtos 1, 5 e 12 (combo)
-- dos dados de exemplo.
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

CALL adega_t_igual('Pré-requisito: migration 012 aplicada (movimento_estoque.tipo tem DEVOLUCAO)', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_estoque' AND COLUMN_NAME = 'tipo'
       AND COLUMN_TYPE LIKE '%''DEVOLUCAO''%'));

-- Contagem ANTES da 017: linhas atuais que violariam cada CHECK novo. Se alguma não for 0, a 017 mostra AVISO,
-- não cria aquele CHECK e o cenário "CHECK existe" correspondente falha.
SELECT CONCAT('Violações antes da 017: movimento_estoque=',
              (SELECT COUNT(*) FROM movimento_estoque WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE')
                 AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0)),
              ', combo quantidade=', (SELECT COUNT(*) FROM tbl_combo WHERE quantidade_produto <= 0),
              ', combo dentro de si=', (SELECT COUNT(*) FROM tbl_combo WHERE tbl_produto_id_combo = tbl_produto_id_produto))
       AS contagem;
CALL adega_t_igual('Dados: nenhuma PERDA/AMOSTRA/AJUSTE de estoque sem autor ou motivo', 0,
    (SELECT COUNT(*) FROM movimento_estoque WHERE tipo IN ('PERDA','AMOSTRA','AJUSTE')
       AND (id_funcionario IS NULL OR motivo IS NULL OR CHAR_LENGTH(TRIM(motivo)) = 0)));
CALL adega_t_igual('Dados: nenhum componente de combo com quantidade <= 0', 0,
    (SELECT COUNT(*) FROM tbl_combo WHERE quantidade_produto <= 0));
CALL adega_t_igual('Dados: nenhum combo como componente de si mesmo', 0,
    (SELECT COUNT(*) FROM tbl_combo WHERE tbl_produto_id_combo = tbl_produto_id_produto));

-- Assinatura do schema tocado pela 017: índices e CHECKs das três tabelas.
-- (Na 1ª execução o MySQL pode remover índices automáticos de FK; por isso a assinatura é tirada só depois de
-- cada execução e comparada entre elas.)
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', INDEX_NAME, '':'', SEQ_IN_INDEX, '':'', COLUMN_NAME)
                         ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME IN (''movimento_estoque'', ''tbl_evento'', ''tbl_combo'')),
    (SELECT GROUP_CONCAT(CONCAT(cc.CONSTRAINT_NAME, ''='', cc.CHECK_CLAUSE) ORDER BY cc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.CHECK_CONSTRAINTS cc
     JOIN information_schema.TABLE_CONSTRAINTS tc
       ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
     WHERE cc.CONSTRAINT_SCHEMA = DATABASE()
       AND tc.TABLE_NAME IN (''movimento_estoque'', ''tbl_evento'', ''tbl_combo''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 017 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/017_endurecimento_estoque_combo_indices.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/017_endurecimento_estoque_combo_indices.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 017 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));
CALL adega_t_igual('Schema: índices novos com as colunas na ordem certa (1 + 2 + 2 colunas)', 5,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND ((TABLE_NAME = 'movimento_estoque' AND INDEX_NAME = 'idx_movimento_estoque_criado'
             AND SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'criado_em')
         OR (TABLE_NAME = 'movimento_estoque' AND INDEX_NAME = 'idx_movimento_estoque_funcionario_criado'
             AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'id_funcionario') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'criado_em')))
         OR (TABLE_NAME = 'tbl_evento' AND INDEX_NAME = 'idx_evento_cliente_data'
             AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'tbl_cliente_id_cliente') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'data_hora_evento'))))));
CALL adega_t_igual('Schema: os 3 CHECKs novos existem', 3,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK'
       AND ((TABLE_NAME = 'movimento_estoque' AND CONSTRAINT_NAME = 'chk_movimento_estoque_responsavel')
         OR (TABLE_NAME = 'tbl_combo' AND CONSTRAINT_NAME IN ('chk_combo_quantidade', 'chk_combo_sem_auto_referencia')))));
CALL adega_t_igual('Schema: FKs de funcionário (estoque), cliente (evento) e combo continuam existindo', 4,
    (SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE()
       AND CONSTRAINT_NAME IN ('fk_movimento_estoque_funcionario', 'fk_evento_cliente',
                               'fk_combo_principal', 'fk_combo_item')));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

SELECT COALESCE(MAX(id_movimento_estoque), 0) INTO @me_antes FROM movimento_estoque;
SET @me = 'INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior,id_evento,id_funcionario,motivo) VALUES (1,';

-- ===== movimento_estoque: PERDA, AMOSTRA e AJUSTE exigem autor e motivo =====
CALL adega_t_rejeita('Estoque: PERDA sem funcionário é rejeitada',
    CONCAT(@me, '''PERDA'',-1,10,9,NULL,NULL,''Garrafa quebrou'')'));
CALL adega_t_rejeita('Estoque: PERDA sem motivo (NULL) é rejeitada',
    CONCAT(@me, '''PERDA'',-1,10,9,NULL,1,NULL)'));
CALL adega_t_rejeita('Estoque: PERDA com motivo só de espaços é rejeitada',
    CONCAT(@me, '''PERDA'',-1,10,9,NULL,1,''   '')'));
CALL adega_t_rejeita('Estoque: AMOSTRA sem funcionário é rejeitada',
    CONCAT(@me, '''AMOSTRA'',-1,10,9,NULL,NULL,''Degustação'')'));
CALL adega_t_rejeita('Estoque: AMOSTRA com motivo vazio é rejeitada',
    CONCAT(@me, '''AMOSTRA'',-1,10,9,NULL,2,'''')'));
CALL adega_t_rejeita('Estoque: AJUSTE sem funcionário é rejeitado',
    CONCAT(@me, '''AJUSTE'',2,10,12,NULL,NULL,''Contagem'')'));
CALL adega_t_rejeita('Estoque: AJUSTE sem motivo é rejeitado',
    CONCAT(@me, '''AJUSTE'',2,10,12,NULL,1,NULL)'));
CALL adega_t_aceita('Estoque: PERDA com funcionário e motivo é aceita',
    CONCAT(@me, '''PERDA'',-1,10,9,NULL,1,''Garrafa quebrou'')'));
CALL adega_t_aceita('Estoque: AMOSTRA com funcionário e motivo é aceita',
    CONCAT(@me, '''AMOSTRA'',-1,9,8,NULL,2,''Degustação'')'));
CALL adega_t_aceita('Estoque: AJUSTE com funcionário e motivo é aceito',
    CONCAT(@me, '''AJUSTE'',2,8,10,NULL,1,''Contagem de inventário'')'));
CALL adega_t_aceita('Estoque: ENTRADA sem motivo continua aceita',
    CONCAT(@me, '''ENTRADA'',6,10,16,NULL,1,NULL)'));
CALL adega_t_aceita('Estoque: VENDA sem funcionário e sem motivo continua aceita',
    CONCAT(@me, '''VENDA'',-1,16,15,NULL,NULL,NULL)'));

-- ===== Consultas que usam os índices novos =====
CALL adega_t_igual('Consulta: movimentos do funcionário 1 hoje no produto 1 (PERDA, AJUSTE, ENTRADA)', 3,
    (SELECT COUNT(*) FROM movimento_estoque
     WHERE id_funcionario = 1 AND criado_em >= CURDATE() AND criado_em < CURDATE() + INTERVAL 1 DAY
       AND id_produto = 1 AND tipo IN ('PERDA','AJUSTE','ENTRADA') AND id_movimento_estoque > @me_antes));
INSERT INTO tbl_evento (tipo, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, data_hora_evento)
VALUES ('RECEBIMENTO', 2, 2, 2, 10.00, 0, 10.00, '2099-01-01 10:00:00');
CALL adega_t_igual('Consulta: extrato do cliente 2 no período (recebimento de teste)', 1,
    (SELECT COUNT(*) FROM tbl_evento
     WHERE tbl_cliente_id_cliente = 2 AND data_hora_evento >= '2099-01-01' AND data_hora_evento < '2099-01-02'));

-- ===== tbl_combo: quantidade > 0 e sem auto-referência =====
CALL adega_t_rejeita('Combo: componente com quantidade 0 é rejeitado',
    'INSERT INTO tbl_combo (tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto) VALUES (12, 1, 0)');
CALL adega_t_rejeita('Combo: componente com quantidade negativa é rejeitado',
    'INSERT INTO tbl_combo (tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto) VALUES (12, 1, -2)');
CALL adega_t_rejeita('Combo: combo como componente de si mesmo é rejeitado',
    'INSERT INTO tbl_combo (tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto) VALUES (12, 12, 1)');
CALL adega_t_rejeita('Combo: alterar quantidade existente para 0 é rejeitado',
    'UPDATE tbl_combo SET quantidade_produto = 0 WHERE tbl_produto_id_combo = 12 AND tbl_produto_id_produto = 5');
CALL adega_t_aceita('Combo: componente com quantidade 2 é aceito',
    'INSERT INTO tbl_combo (tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto) VALUES (12, 1, 2)');

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
