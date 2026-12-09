-- Cenários de aceite da migration 022: composição de drink com ml por ingrediente (quantidade_ml em tbl_combo e
-- evento_combo_item, com chk_combo_ml e chk_evento_combo_item_ml).
--
-- PRÉ-REQUISITO: migrations 017 (CHECKs de tbl_combo) e 019 (evento_combo_item) aplicadas.
-- ATENÇÃO: a PARTE 1 APLICA a migration 022 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 022 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Vendas e combos existentes: na 1ª aplicação da 022, todas as linhas existentes precisam sair com quantidade_ml
-- NULL (sem backfill). Se a 022 já estava aplicada, podem existir linhas em ml legítimas (o seed novo grava o drink
-- 11 em ml; o sistema também grava): a prova passa a ser que reaplicar não altera quantidade_ml de nenhuma linha.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_022.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionário 2 e produtos 4, 5 e 9 dos dados de exemplo; cria um
-- drink de teste dentro da transação.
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

-- Impressão digital das colunas que a 022 não pode mexer: composição cadastrada e composição gravada na venda.
DROP PROCEDURE IF EXISTS adega_t_checksum_composicao$$
CREATE PROCEDURE adega_t_checksum_composicao(OUT p_md5 CHAR(32))
BEGIN
    SELECT MD5(CONCAT_WS('#',
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', tbl_produto_id_combo, tbl_produto_id_produto, quantidade_produto)
                ORDER BY tbl_produto_id_combo, tbl_produto_id_produto SEPARATOR ';'), '') FROM tbl_combo),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_evento, id_combo, id_componente, quantidade_por_combo,
                quantidade_total) ORDER BY id_evento, id_combo, id_componente SEPARATOR ';'), '') FROM evento_combo_item)))
      INTO p_md5;
END$$

-- Impressão digital de quantidade_ml nas duas tabelas. Só existe depois da 022: antes dela devolve NULL
-- (SQL dinâmico, para o arquivo não quebrar quando as colunas ainda não existem).
DROP PROCEDURE IF EXISTS adega_t_checksum_ml$$
CREATE PROCEDURE adega_t_checksum_ml(OUT p_md5 CHAR(32))
BEGIN
    SET @adega_t_ml = NULL;
    IF EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_combo' AND COLUMN_NAME = 'quantidade_ml')
       AND EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item' AND COLUMN_NAME = 'quantidade_ml') THEN
        SET @adega_t_sql = CONCAT('SELECT MD5(CONCAT_WS(''#'', ',
            '(SELECT IFNULL(GROUP_CONCAT(CONCAT_WS(''|'', tbl_produto_id_combo, tbl_produto_id_produto, ',
            'IFNULL(quantidade_ml,''N'')) ORDER BY tbl_produto_id_combo, tbl_produto_id_produto SEPARATOR '';''), '''') ',
            'FROM tbl_combo), ',
            '(SELECT IFNULL(GROUP_CONCAT(CONCAT_WS(''|'', id_evento, id_combo, id_componente, ',
            'IFNULL(quantidade_ml,''N'')) ORDER BY id_evento, id_combo, id_componente SEPARATOR '';''), '''') ',
            'FROM evento_combo_item))) INTO @adega_t_ml');
        PREPARE adega_t_stmt FROM @adega_t_sql;
        EXECUTE adega_t_stmt;
        DEALLOCATE PREPARE adega_t_stmt;
    END IF;
    SET p_md5 = @adega_t_ml;
END$$
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 017 aplicada (chk_combo_quantidade)', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_combo' AND CONSTRAINT_NAME = 'chk_combo_quantidade'));
CALL adega_t_igual('Pré-requisito: migration 019 aplicada (tabela evento_combo_item)', 1,
    (SELECT COUNT(*) FROM information_schema.TABLES
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'evento_combo_item'));

SELECT COUNT(*) INTO @adega_t_022_ja_aplicada FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_combo' AND COLUMN_NAME = 'quantidade_ml';
SELECT CONCAT('022 já aplicada antes deste arquivo: ', IF(@adega_t_022_ja_aplicada > 0, 'sim', 'não')) AS situacao;

CALL adega_t_checksum_composicao(@adega_t_antes);
CALL adega_t_checksum_ml(@adega_t_ml_antes);
SELECT COUNT(*) INTO @adega_t_combo_antes FROM tbl_combo;
SELECT COUNT(*) INTO @adega_t_eci_antes FROM evento_combo_item;

DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', COLUMN_NAME, '':'', COLUMN_TYPE, '':'', IS_NULLABLE)
                         ORDER BY TABLE_NAME, ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (''tbl_combo'', ''evento_combo_item'')),
    (SELECT GROUP_CONCAT(CONCAT(tc.TABLE_NAME, ''.'', tc.CONSTRAINT_NAME, '':'', tc.CONSTRAINT_TYPE)
                         ORDER BY tc.TABLE_NAME, tc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.TABLE_CONSTRAINTS tc
     WHERE tc.CONSTRAINT_SCHEMA = DATABASE() AND tc.TABLE_NAME IN (''tbl_combo'', ''evento_combo_item''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 022 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/022_composicao_drink_ml.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/022_composicao_drink_ml.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 022 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));

CALL adega_t_checksum_composicao(@adega_t_depois);
CALL adega_t_igual('Existentes: combos e composições de venda idênticos antes e depois (fora quantidade_ml)', 1,
    @adega_t_antes = @adega_t_depois);
CALL adega_t_igual('Existentes: número de linhas de tbl_combo não mudou', @adega_t_combo_antes,
    (SELECT COUNT(*) FROM tbl_combo));
CALL adega_t_igual('Existentes: número de linhas de evento_combo_item não mudou', @adega_t_eci_antes,
    (SELECT COUNT(*) FROM evento_combo_item));
-- 1ª aplicação: sem backfill, todas as linhas existentes ficam com quantidade_ml NULL.
-- 022 já aplicada: linhas em ml podem ser legítimas; a prova é que reaplicar não mexe em quantidade_ml.
CALL adega_t_igual('Sem backfill: combos existentes ficam com quantidade_ml NULL (1ª aplicação)', 0,
    IF(@adega_t_022_ja_aplicada > 0, 0, (SELECT COUNT(*) FROM tbl_combo WHERE quantidade_ml IS NOT NULL)));
CALL adega_t_igual('Sem backfill: vendas existentes ficam com quantidade_ml NULL (1ª aplicação)', 0,
    IF(@adega_t_022_ja_aplicada > 0, 0, (SELECT COUNT(*) FROM evento_combo_item WHERE quantidade_ml IS NOT NULL)));
CALL adega_t_checksum_ml(@adega_t_ml_depois);
CALL adega_t_igual('Reaplicar não altera quantidade_ml de combos e vendas existentes (022 já aplicada)', 1,
    IF(@adega_t_022_ja_aplicada > 0, @adega_t_ml_antes <=> @adega_t_ml_depois, 1));

CALL adega_t_igual('Schema: quantidade_ml INT NULL em tbl_combo e evento_combo_item', 2,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN ('tbl_combo', 'evento_combo_item')
       AND COLUMN_NAME = 'quantidade_ml' AND COLUMN_TYPE = 'int' AND IS_NULLABLE = 'YES'));
CALL adega_t_igual('Schema: CHECKs chk_combo_ml e chk_evento_combo_item_ml existem', 2,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK'
       AND ((TABLE_NAME = 'tbl_combo' AND CONSTRAINT_NAME = 'chk_combo_ml')
         OR (TABLE_NAME = 'evento_combo_item' AND CONSTRAINT_NAME = 'chk_evento_combo_item_ml'))));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

-- Drink de teste (categoria DRINK), para não depender da composição do drink 11 do seed.
SELECT id_categoria INTO @cat_drink FROM dmsao_categoria WHERE categoria = 'DRINK' LIMIT 1;
INSERT INTO tbl_produto (nome, preco, ativo, embalagem, volume_ml, id_categoria, qtd_minimo, qtd_unidade)
VALUES ('Drink teste 022', 25.00, 1, 'N/D', 300, @cat_drink, 0, 0);
SET @drink = LAST_INSERT_ID();

-- ===== Composição cadastrada (tbl_combo) =====
SET @co = CONCAT('INSERT INTO tbl_combo (tbl_produto_id_combo,tbl_produto_id_produto,quantidade_produto,quantidade_ml) VALUES (', @drink, ',');
CALL adega_t_aceita('Cadastro: linha em ml válida (1 porção de 200 ml) é aceita',
    CONCAT(@co, '4,1,200)'));
CALL adega_t_rejeita('Cadastro: ml = 0 é rejeitado (chk_combo_ml)',
    CONCAT(@co, '5,1,0)'));
CALL adega_t_rejeita('Cadastro: ml com quantidade_produto = 2 é rejeitado (chk_combo_ml)',
    CONCAT(@co, '5,2,50)'));
CALL adega_t_rejeita('Cadastro: ml negativo é rejeitado (chk_combo_ml)',
    CONCAT(@co, '5,1,-10)'));
CALL adega_t_aceita('Cadastro: linha em unidades (quantidade_ml NULL) continua aceita',
    CONCAT(@co, '9,2,NULL)'));
CALL adega_t_aceita('Cadastro: inserção no formato antigo (sem quantidade_ml) continua aceita',
    CONCAT('INSERT INTO tbl_combo (tbl_produto_id_combo,tbl_produto_id_produto,quantidade_produto) VALUES (', @drink, ',5,1)'));
CALL adega_t_rejeita('Cadastro: mudar para quantidade_produto = 2 uma linha em ml é rejeitado (chk_combo_ml)',
    CONCAT('UPDATE tbl_combo SET quantidade_produto = 2 WHERE tbl_produto_id_combo = ', @drink, ' AND tbl_produto_id_produto = 4'));

-- ===== Composição gravada na venda (evento_combo_item): 3 drinks =====
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total)
VALUES ('VENDA', 'PIX', 1, 2, 2, 75.00, 0, 75.00);
SET @venda = LAST_INSERT_ID();
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES (@venda, @drink, 3, 25.00, 75.00);

SET @ec = CONCAT('INSERT INTO evento_combo_item (id_evento,id_combo,id_componente,quantidade_por_combo,quantidade_total,quantidade_ml) VALUES (', @venda, ',', @drink, ',');
CALL adega_t_aceita('Venda: linha em ml válida (200 ml x 3 drinks) é aceita',
    CONCAT(@ec, '4,1,3,200)'));
CALL adega_t_rejeita('Venda: ml = 0 é rejeitado (chk_evento_combo_item_ml)',
    CONCAT(@ec, '5,1,3,0)'));
CALL adega_t_rejeita('Venda: ml com quantidade_por_combo = 2 é rejeitado (chk_evento_combo_item_ml)',
    CONCAT(@ec, '5,2,6,50)'));
CALL adega_t_rejeita('Venda: ml negativo é rejeitado (chk_evento_combo_item_ml)',
    CONCAT(@ec, '5,1,3,-10)'));
CALL adega_t_aceita('Venda: linha em unidades (quantidade_ml NULL) continua aceita',
    CONCAT(@ec, '9,2,6,NULL)'));

CALL adega_t_igual('Consulta: ml total da linha em ml = quantidade_ml x quantidade_total = 600', 600,
    (SELECT quantidade_ml * quantidade_total FROM evento_combo_item
     WHERE id_evento = @venda AND id_combo = @drink AND id_componente = 4));
CALL adega_t_igual('Consulta: linha em unidades segue em unidades (6) e sem ml', 1,
    (SELECT COUNT(*) FROM evento_combo_item
     WHERE id_evento = @venda AND id_combo = @drink AND id_componente = 9
       AND quantidade_total = 6 AND quantidade_ml IS NULL));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP PROCEDURE IF EXISTS adega_t_checksum_composicao;
DROP PROCEDURE IF EXISTS adega_t_checksum_ml;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
