-- Cenários de aceite da migration 023: custo_total (R$) em movimento_estoque e movimento_volume, com
-- chk_movimento_estoque_custo e chk_movimento_volume_custo (custo_total IS NULL OR custo_total >= 0).
--
-- PRÉ-REQUISITO: migrations 009 (tabelas de movimento), 015 (índices (tipo, criado_em)) e 017 aplicadas.
-- ATENÇÃO: a PARTE 1 APLICA a migration 023 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 023 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- "Banco do zero x migrations em sequência, mesmo resultado": este arquivo NÃO recria o banco (o
-- script_create_database.sql começa com DROP DATABASE e o scripts/aplicar-migrations.ps1 roda os cenários num banco
-- com dados). A equivalência é provada rodando ESTE MESMO arquivo nos dois bancos:
--   1) banco migrado (aplicar-migrations.ps1 ou SOURCE das migrations em ordem);
--   2) banco recriado do zero (script_create_database.sql, que já tem a 023).
-- Nos dois, os cenários "Schema" conferem a mesma definição: tipo DECIMAL(12,2) NULL, coluna logo depois de
-- criado_em, CHECK com a mesma cláusula nas duas tabelas, e o índice (tipo, criado_em) da 015.
-- Movimentos existentes: na 1ª aplicação da 023 ficam todos com custo_total NULL (sem backfill). Se a 023 já estava
-- aplicada (ex.: banco do zero ou com uso), a prova é que reaplicar não altera custo_total de nenhuma linha.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_023.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionário 2 e produto 4 dos dados de exemplo; cria uma garrafa de
-- teste dentro da transação.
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

-- Impressão digital das colunas que a 023 não pode mexer (movimentos existentes, fora custo_total).
DROP PROCEDURE IF EXISTS adega_t_checksum_movimentos$$
CREATE PROCEDURE adega_t_checksum_movimentos(OUT p_md5 CHAR(32))
BEGIN
    SELECT MD5(CONCAT_WS('#',
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_movimento_estoque, id_produto, tipo, quantidade_delta,
                saldo_anterior, saldo_posterior, IFNULL(id_evento,'N'), IFNULL(id_funcionario,'N'), IFNULL(motivo,'N'),
                criado_em) ORDER BY id_movimento_estoque SEPARATOR ';'), '') FROM movimento_estoque),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_movimento_volume, id_unidade_bebida, tipo, ml_delta, ml_anterior,
                ml_posterior, IFNULL(id_produto_vendido,'N'), IFNULL(id_evento,'N'), IFNULL(id_funcionario,'N'),
                IFNULL(motivo,'N'), criado_em) ORDER BY id_movimento_volume SEPARATOR ';'), '') FROM movimento_volume)))
      INTO p_md5;
END$$

-- Impressão digital de custo_total nas duas tabelas. Só existe depois da 023: antes dela devolve NULL
-- (SQL dinâmico, para o arquivo não quebrar quando as colunas ainda não existem).
DROP PROCEDURE IF EXISTS adega_t_checksum_custo$$
CREATE PROCEDURE adega_t_checksum_custo(OUT p_md5 CHAR(32))
BEGIN
    SET @adega_t_custo = NULL;
    IF EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_estoque' AND COLUMN_NAME = 'custo_total')
       AND EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_volume' AND COLUMN_NAME = 'custo_total') THEN
        SET @adega_t_sql = CONCAT('SELECT MD5(CONCAT_WS(''#'', ',
            '(SELECT IFNULL(GROUP_CONCAT(CONCAT_WS(''|'', id_movimento_estoque, IFNULL(custo_total,''N'')) ',
            'ORDER BY id_movimento_estoque SEPARATOR '';''), '''') FROM movimento_estoque), ',
            '(SELECT IFNULL(GROUP_CONCAT(CONCAT_WS(''|'', id_movimento_volume, IFNULL(custo_total,''N'')) ',
            'ORDER BY id_movimento_volume SEPARATOR '';''), '''') FROM movimento_volume))) INTO @adega_t_custo');
        PREPARE adega_t_stmt FROM @adega_t_sql;
        EXECUTE adega_t_stmt;
        DEALLOCATE PREPARE adega_t_stmt;
    END IF;
    SET p_md5 = @adega_t_custo;
END$$
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 015 aplicada (índices (tipo, criado_em) nas duas tabelas)', 2,
    (SELECT COUNT(DISTINCT TABLE_NAME) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND ((TABLE_NAME = 'movimento_volume' AND INDEX_NAME = 'idx_movimento_volume_tipo_criado')
         OR (TABLE_NAME = 'movimento_estoque' AND INDEX_NAME = 'idx_movimento_estoque_tipo_criado'))));
CALL adega_t_igual('Pré-requisito: migration 017 aplicada (chk_movimento_estoque_responsavel)', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_estoque'
       AND CONSTRAINT_NAME = 'chk_movimento_estoque_responsavel'));

SELECT COUNT(*) INTO @adega_t_023_ja_aplicada FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_estoque' AND COLUMN_NAME = 'custo_total';
SELECT CONCAT('023 já aplicada antes deste arquivo: ', IF(@adega_t_023_ja_aplicada > 0, 'sim', 'não')) AS situacao;

CALL adega_t_checksum_movimentos(@adega_t_antes);
CALL adega_t_checksum_custo(@adega_t_custo_antes);
SELECT COUNT(*) INTO @adega_t_me_antes FROM movimento_estoque;
SELECT COUNT(*) INTO @adega_t_mv_antes FROM movimento_volume;

DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', COLUMN_NAME, '':'', COLUMN_TYPE, '':'', IS_NULLABLE)
                         ORDER BY TABLE_NAME, ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (''movimento_estoque'', ''movimento_volume'')),
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', INDEX_NAME, '':'', SEQ_IN_INDEX, '':'', COLUMN_NAME)
                         ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (''movimento_estoque'', ''movimento_volume'')),
    (SELECT GROUP_CONCAT(CONCAT(tc.TABLE_NAME, ''.'', tc.CONSTRAINT_NAME, '':'', tc.CONSTRAINT_TYPE)
                         ORDER BY tc.TABLE_NAME, tc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.TABLE_CONSTRAINTS tc
     WHERE tc.CONSTRAINT_SCHEMA = DATABASE() AND tc.TABLE_NAME IN (''movimento_estoque'', ''movimento_volume''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 023 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/023_custo_total_movimentos.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/023_custo_total_movimentos.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 023 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));

CALL adega_t_checksum_movimentos(@adega_t_depois);
CALL adega_t_igual('Existentes: movimentos idênticos antes e depois (fora custo_total)', 1,
    @adega_t_antes = @adega_t_depois);
CALL adega_t_igual('Existentes: número de movimentos de estoque não mudou', @adega_t_me_antes,
    (SELECT COUNT(*) FROM movimento_estoque));
CALL adega_t_igual('Existentes: número de movimentos de volume não mudou', @adega_t_mv_antes,
    (SELECT COUNT(*) FROM movimento_volume));
-- 1ª aplicação: sem backfill, todos os movimentos existentes ficam com custo_total NULL.
-- 023 já aplicada: custos podem ser legítimos (gravados pelo sistema); a prova é que reaplicar não mexe neles.
CALL adega_t_igual('Sem backfill: movimentos de estoque existentes ficam com custo_total NULL (1ª aplicação)', 0,
    IF(@adega_t_023_ja_aplicada > 0, 0, (SELECT COUNT(*) FROM movimento_estoque WHERE custo_total IS NOT NULL)));
CALL adega_t_igual('Sem backfill: movimentos de volume existentes ficam com custo_total NULL (1ª aplicação)', 0,
    IF(@adega_t_023_ja_aplicada > 0, 0, (SELECT COUNT(*) FROM movimento_volume WHERE custo_total IS NOT NULL)));
CALL adega_t_checksum_custo(@adega_t_custo_depois);
CALL adega_t_igual('Reaplicar não altera custo_total dos movimentos existentes (023 já aplicada)', 1,
    IF(@adega_t_023_ja_aplicada > 0, @adega_t_custo_antes <=> @adega_t_custo_depois, 1));

-- ===== Schema: mesma definição no banco migrado e no banco recriado pelo script_create_database.sql =====
CALL adega_t_igual('Schema: custo_total DECIMAL(12,2) NULL, sem DEFAULT, nas duas tabelas', 2,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN ('movimento_estoque', 'movimento_volume')
       AND COLUMN_NAME = 'custo_total' AND COLUMN_TYPE = 'decimal(12,2)' AND IS_NULLABLE = 'YES'
       AND COLUMN_DEFAULT IS NULL));
CALL adega_t_igual('Schema: custo_total vem logo depois de criado_em nas duas tabelas (mesma posição do script)', 2,
    (SELECT COUNT(*) FROM information_schema.COLUMNS c
     JOIN information_schema.COLUMNS ant
       ON ant.TABLE_SCHEMA = c.TABLE_SCHEMA AND ant.TABLE_NAME = c.TABLE_NAME
      AND ant.ORDINAL_POSITION = c.ORDINAL_POSITION - 1 AND ant.COLUMN_NAME = 'criado_em'
     WHERE c.TABLE_SCHEMA = DATABASE() AND c.TABLE_NAME IN ('movimento_estoque', 'movimento_volume')
       AND c.COLUMN_NAME = 'custo_total'));
CALL adega_t_igual('Schema: CHECKs chk_movimento_estoque_custo e chk_movimento_volume_custo existem', 2,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK'
       AND ((TABLE_NAME = 'movimento_estoque' AND CONSTRAINT_NAME = 'chk_movimento_estoque_custo')
         OR (TABLE_NAME = 'movimento_volume' AND CONSTRAINT_NAME = 'chk_movimento_volume_custo'))));
CALL adega_t_igual('Schema: os dois CHECKs têm a mesma cláusula', 1,
    (SELECT COUNT(DISTINCT CHECK_CLAUSE) FROM information_schema.CHECK_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE()
       AND CONSTRAINT_NAME IN ('chk_movimento_estoque_custo', 'chk_movimento_volume_custo')));
CALL adega_t_igual('Schema: idx_movimento_volume_tipo_criado continua (tipo, criado_em)', 2,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_volume'
       AND INDEX_NAME = 'idx_movimento_volume_tipo_criado'
       AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'tipo') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'criado_em'))));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

-- ===== movimento_estoque (produto 4, saldo fictício 10) =====
SET @me = 'INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior,id_funcionario,motivo,custo_total) VALUES (4,';
CALL adega_t_aceita('Estoque: custo_total NULL é aceito (PERDA sem custo confiável)',
    CONCAT(@me, '''PERDA'',-1,10,9,2,''Garrafa quebrada'',NULL)'));
CALL adega_t_aceita('Estoque: custo_total 0 é aceito (AMOSTRA)',
    CONCAT(@me, '''AMOSTRA'',-1,9,8,2,''Degustação'',0)'));
CALL adega_t_aceita('Estoque: custo_total positivo é aceito (PERDA de R$ 32,50)',
    CONCAT(@me, '''PERDA'',-1,8,7,2,''Garrafa quebrada'',32.50)'));
CALL adega_t_rejeita('Estoque: custo_total negativo é recusado (chk_movimento_estoque_custo)',
    CONCAT(@me, '''PERDA'',-1,7,6,2,''Garrafa quebrada'',-0.01)'));
CALL adega_t_aceita('Estoque: inserção no formato antigo (sem custo_total) continua aceita',
    'INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior) VALUES (4,''ENTRADA'',5,7,12)');
SET @me_id = LAST_INSERT_ID();
CALL adega_t_igual('Estoque: formato antigo fica com custo_total NULL', 1,
    (SELECT COUNT(*) FROM movimento_estoque WHERE id_movimento_estoque = @me_id AND custo_total IS NULL));
CALL adega_t_rejeita('Estoque: UPDATE para custo_total negativo é recusado',
    CONCAT('UPDATE movimento_estoque SET custo_total = -1 WHERE id_movimento_estoque = ', @me_id));

-- ===== movimento_volume (garrafa de teste do produto 4) =====
INSERT INTO tbl_unidade_bebida (ml_inicial, ml_atual, status, id_produto, aberta_em) VALUES (998, 998, 'ABERTO', 4, NOW());
SET @garrafa = LAST_INSERT_ID();
SET @mv = CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_funcionario,motivo,custo_total) VALUES (', @garrafa, ',');
CALL adega_t_aceita('Volume: custo_total NULL é aceito (PERDA sem custo confiável)',
    CONCAT(@mv, '''PERDA'',-50,998,948,2,''Derramou'',NULL)'));
CALL adega_t_aceita('Volume: custo_total 0 é aceito (AMOSTRA)',
    CONCAT(@mv, '''AMOSTRA'',-20,948,928,2,''Degustação'',0)'));
CALL adega_t_aceita('Volume: custo_total positivo é aceito (PERDA de R$ 2,26)',
    CONCAT(@mv, '''PERDA'',-50,928,878,2,''Derramou'',2.26)'));
CALL adega_t_rejeita('Volume: custo_total negativo é recusado (chk_movimento_volume_custo)',
    CONCAT(@mv, '''PERDA'',-50,878,828,2,''Derramou'',-1)'));
CALL adega_t_aceita('Volume: inserção no formato antigo (sem custo_total) continua aceita',
    CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior) VALUES (', @garrafa, ',''ABERTURA'',0,878,878)'));
SET @mv_id = LAST_INSERT_ID();
CALL adega_t_igual('Volume: formato antigo fica com custo_total NULL', 1,
    (SELECT COUNT(*) FROM movimento_volume WHERE id_movimento_volume = @mv_id AND custo_total IS NULL));
CALL adega_t_rejeita('Volume: UPDATE para custo_total negativo é recusado',
    CONCAT('UPDATE movimento_volume SET custo_total = -1 WHERE id_movimento_volume = ', @mv_id));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP PROCEDURE IF EXISTS adega_t_checksum_movimentos;
DROP PROCEDURE IF EXISTS adega_t_checksum_custo;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
