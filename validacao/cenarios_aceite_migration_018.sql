-- Cenários de aceite da migration 018: tabela promocao (produto ou categoria, vigência, tipo de benefício) e
-- preco_cheio, desconto_promocao e id_promocao em item_evento, com CHECKs de coerência do item.
--
-- PRÉ-REQUISITO: migration 004 aplicada (item_evento.preco_unitario e subtotal_item).
-- ATENÇÃO: a PARTE 1 APLICA a migration 018 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 018 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_018.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 1 e 2 e produtos 1 a 6 dos dados de exemplo.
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

-- Impressão digital dos números que não podem mudar: vw_caixa_resumo (todas as colunas que existirem), totais de
-- venda do dashboard e valores dos itens. Limitada ao que já existia no início deste arquivo (caixas até
-- p_corte_caixa, eventos e itens até p_corte_evento), para não depender de dados novos.
DROP PROCEDURE IF EXISTS adega_t_checksum_numeros$$
CREATE PROCEDURE adega_t_checksum_numeros(IN p_corte_caixa INT, IN p_corte_evento INT, OUT p_md5 CHAR(32))
BEGIN
    DECLARE v_view TEXT;
    SELECT GROUP_CONCAT(CONCAT('IFNULL(`', COLUMN_NAME, '`,''N'')') ORDER BY ORDINAL_POSITION SEPARATOR ',')
      INTO v_view
      FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vw_caixa_resumo';
    SET @adega_t_sql = CONCAT('SELECT IFNULL(GROUP_CONCAT(CONCAT_WS(''|'',', v_view,
                              ') ORDER BY id_caixa SEPARATOR ''#''), '''') INTO @adega_t_view FROM vw_caixa_resumo',
                              ' WHERE id_caixa <= ', p_corte_caixa);
    PREPARE adega_t_stmt FROM @adega_t_sql;
    EXECUTE adega_t_stmt;
    DEALLOCATE PREPARE adega_t_stmt;
    SELECT MD5(CONCAT_WS('#', @adega_t_view,
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', DATE(data_hora_evento), status, IFNULL(subtotal,'N'),
                desconto_valor, IFNULL(total,'N')) ORDER BY id_evento SEPARATOR ';'), '')
         FROM tbl_evento WHERE tipo = 'VENDA' AND id_evento <= p_corte_evento),
        (SELECT IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_evento, id_produto, quantidade, IFNULL(preco_unitario,'N'),
                IFNULL(subtotal_item,'N')) ORDER BY id_evento, id_produto SEPARATOR ';'), '')
         FROM item_evento WHERE id_evento <= p_corte_evento)))
      INTO p_md5;
END$$

-- Impressão digital das colunas de promoção dos itens até p_corte_evento. Só existe depois da 018: antes dela
-- devolve NULL (SQL dinâmico, para o arquivo não quebrar quando as colunas ainda não existem).
DROP PROCEDURE IF EXISTS adega_t_checksum_promocao_itens$$
CREATE PROCEDURE adega_t_checksum_promocao_itens(IN p_corte_evento INT, OUT p_md5 CHAR(32))
BEGIN
    SET @adega_t_promo = NULL;
    IF EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'item_evento' AND COLUMN_NAME = 'preco_cheio') THEN
        SET @adega_t_sql = CONCAT('SELECT MD5(IFNULL(GROUP_CONCAT(CONCAT_WS(''|'', id_evento, id_produto, ',
            'IFNULL(preco_cheio,''N''), desconto_promocao, IFNULL(id_promocao,''N'')) ',
            'ORDER BY id_evento, id_produto SEPARATOR '';''), '''')) INTO @adega_t_promo ',
            'FROM item_evento WHERE id_evento <= ', p_corte_evento);
        PREPARE adega_t_stmt FROM @adega_t_sql;
        EXECUTE adega_t_stmt;
        DEALLOCATE PREPARE adega_t_stmt;
    END IF;
    SET p_md5 = @adega_t_promo;
END$$
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 004 aplicada (item_evento.preco_unitario)', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'item_evento' AND COLUMN_NAME = 'preco_unitario'));

-- Corte: o que existia no início deste arquivo. Contagens e impressões digitais olham só para eventos, itens e
-- caixas até aqui, para não depender de dados novos: depois da 018 o sistema grava itens com promoção, e esses
-- itens não são "vendas antigas".
SELECT COUNT(*) INTO @adega_t_018_ja_aplicada FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'item_evento' AND COLUMN_NAME = 'preco_cheio';
SELECT IFNULL(MAX(id_evento), 0) INTO @adega_t_corte_evento FROM tbl_evento;
SELECT IFNULL(MAX(id_caixa), 0) INTO @adega_t_corte_caixa FROM caixa;

-- Contagem ANTES da 018: itens que violariam chk_item_evento_subtotal. Se não for 0, a 018 mostra AVISO,
-- não cria o CHECK e o cenário "CHECKs existem" falha.
SELECT CONCAT('Violações antes da 018 (eventos até o id ', @adega_t_corte_evento,
              '): item_evento subtotal <> quantidade x preço = ',
              (SELECT COUNT(*) FROM item_evento WHERE id_evento <= @adega_t_corte_evento
                 AND preco_unitario IS NOT NULL AND subtotal_item IS NOT NULL
                 AND subtotal_item <> quantidade * preco_unitario),
              IF(@adega_t_018_ja_aplicada > 0, ' (018 já estava aplicada)', '')) AS contagem;
CALL adega_t_igual('Dados: nenhum item com subtotal_item <> quantidade x preco_unitario', 0,
    (SELECT COUNT(*) FROM item_evento WHERE id_evento <= @adega_t_corte_evento
       AND preco_unitario IS NOT NULL AND subtotal_item IS NOT NULL
       AND subtotal_item <> quantidade * preco_unitario));

CALL adega_t_checksum_numeros(@adega_t_corte_caixa, @adega_t_corte_evento, @adega_t_antes);
CALL adega_t_checksum_promocao_itens(@adega_t_corte_evento, @adega_t_promo_antes);
SELECT COUNT(*) INTO @adega_t_itens_antes FROM item_evento WHERE id_evento <= @adega_t_corte_evento;

DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', COLUMN_NAME, '':'', COLUMN_TYPE, '':'', IS_NULLABLE, '':'',
                                IFNULL(COLUMN_DEFAULT, ''-'')) ORDER BY TABLE_NAME, ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (''promocao'', ''item_evento'')),
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', INDEX_NAME, '':'', SEQ_IN_INDEX, '':'', COLUMN_NAME)
                         ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (''promocao'', ''item_evento'')),
    (SELECT GROUP_CONCAT(CONCAT(tc.TABLE_NAME, ''.'', tc.CONSTRAINT_NAME, '':'', tc.CONSTRAINT_TYPE)
                         ORDER BY tc.TABLE_NAME, tc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.TABLE_CONSTRAINTS tc
     WHERE tc.CONSTRAINT_SCHEMA = DATABASE() AND tc.TABLE_NAME IN (''promocao'', ''item_evento''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 018 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/018_promocao.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/018_promocao.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 018 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));

CALL adega_t_checksum_numeros(@adega_t_corte_caixa, @adega_t_corte_evento, @adega_t_depois);
CALL adega_t_igual('Números: vw_caixa_resumo, totais de venda e itens idênticos antes e depois', 1,
    @adega_t_antes = @adega_t_depois);
-- 1ª aplicação: nenhum item que existia antes da 018 pode sair com preço cheio, desconto ou promoção.
-- 018 já aplicada: os itens até o corte podem ter promoção legítima (gravada pelo sistema depois da 018); a prova
-- é que a nova execução não mexe nessas colunas (impressão digital idêntica antes e depois).
CALL adega_t_igual('Vendas antigas: nenhum item ganhou preço cheio, desconto ou promoção', 0,
    IF(@adega_t_018_ja_aplicada > 0, 0,
       (SELECT COUNT(*) FROM item_evento
        WHERE id_evento <= @adega_t_corte_evento
          AND (preco_cheio IS NOT NULL OR desconto_promocao <> 0 OR id_promocao IS NOT NULL))));
CALL adega_t_checksum_promocao_itens(@adega_t_corte_evento, @adega_t_promo_depois);
CALL adega_t_igual('Vendas existentes: preço cheio, desconto e promoção dos itens não mudam ao reaplicar', 1,
    IF(@adega_t_018_ja_aplicada > 0, @adega_t_promo_antes <=> @adega_t_promo_depois, 1));
CALL adega_t_igual('Vendas antigas: número de itens não mudou', @adega_t_itens_antes,
    (SELECT COUNT(*) FROM item_evento WHERE id_evento <= @adega_t_corte_evento));

CALL adega_t_igual('Schema: item_evento tem preco_cheio NULL, desconto_promocao NOT NULL DEFAULT 0, id_promocao NULL', 3,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'item_evento'
       AND ((COLUMN_NAME = 'preco_cheio' AND COLUMN_TYPE = 'decimal(10,2)' AND IS_NULLABLE = 'YES')
         OR (COLUMN_NAME = 'desconto_promocao' AND COLUMN_TYPE = 'decimal(10,2)' AND IS_NULLABLE = 'NO'
             AND COLUMN_DEFAULT IN ('0', '0.00'))
         OR (COLUMN_NAME = 'id_promocao' AND COLUMN_TYPE = 'int' AND IS_NULLABLE = 'YES'))));
CALL adega_t_igual('Schema: CHECKs de promocao e item_evento existem (6 + 2)', 8,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK'
       AND CONSTRAINT_NAME IN ('chk_promocao_nome', 'chk_promocao_alvo', 'chk_promocao_tipo_beneficio',
                               'chk_promocao_valor', 'chk_promocao_vigencia', 'chk_promocao_ativo',
                               'chk_item_evento_subtotal', 'chk_item_evento_promocao')));
CALL adega_t_igual('Schema: FKs de promocao (produto, categoria, criador) e item_evento -> promocao', 4,
    (SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE()
       AND CONSTRAINT_NAME IN ('fk_promocao_produto', 'fk_promocao_categoria', 'fk_promocao_criador',
                               'fk_item_evento_promocao')));
CALL adega_t_igual('Schema: idx_promocao_vigencia (ativo, inicio_vigencia, fim_vigencia)', 3,
    (SELECT COUNT(*) FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'promocao' AND INDEX_NAME = 'idx_promocao_vigencia'
       AND ((SEQ_IN_INDEX = 1 AND COLUMN_NAME = 'ativo') OR (SEQ_IN_INDEX = 2 AND COLUMN_NAME = 'inicio_vigencia')
         OR (SEQ_IN_INDEX = 3 AND COLUMN_NAME = 'fim_vigencia'))));
CALL adega_t_igual('Schema: chk_evento_total continua existindo', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'tbl_evento' AND CONSTRAINT_NAME = 'chk_evento_total'));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

SET @agora = NOW();
SELECT id_categoria INTO @cat6 FROM tbl_produto WHERE id_produto = 6;

-- P1: produto 1, R$ 2,00 por unidade, vigente.
INSERT INTO promocao (nome, alvo, id_produto, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador)
VALUES ('Produto 1 com R$ 2 off', 'PRODUTO', 1, 'VALOR', 2.00, @agora - INTERVAL 1 DAY, @agora + INTERVAL 1 DAY, 1);
SET @p1 = LAST_INSERT_ID();
-- P2: categoria do produto 6, R$ 1,00 por unidade, vigente.
INSERT INTO promocao (nome, alvo, id_categoria, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador)
VALUES ('Categoria com R$ 1 off', 'CATEGORIA', @cat6, 'VALOR', 1.00, @agora - INTERVAL 1 HOUR, @agora + INTERVAL 7 DAY, 1);
SET @p2 = LAST_INSERT_ID();
-- P3: produto 1, 10%, vencida ontem.
INSERT INTO promocao (nome, alvo, id_produto, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador)
VALUES ('Produto 1 vencida', 'PRODUTO', 1, 'PERCENTUAL', 10.00, @agora - INTERVAL 10 DAY, @agora - INTERVAL 1 DAY, 1);
SET @p3 = LAST_INSERT_ID();
-- P4: produto 1, começa amanhã.
INSERT INTO promocao (nome, alvo, id_produto, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador)
VALUES ('Produto 1 futura', 'PRODUTO', 1, 'PERCENTUAL', 15.00, @agora + INTERVAL 1 DAY, @agora + INTERVAL 2 DAY, 1);
SET @p4 = LAST_INSERT_ID();
-- P5: produto 1, vigente mas inativa.
INSERT INTO promocao (nome, alvo, id_produto, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, ativo, id_funcionario_criador)
VALUES ('Produto 1 inativa', 'PRODUTO', 1, 'VALOR', 3.00, @agora - INTERVAL 1 DAY, @agora + INTERVAL 1 DAY, 0, 1);
SET @p5 = LAST_INSERT_ID();
-- P6: produto 3, 10%, vigente (usada no item percentual).
INSERT INTO promocao (nome, alvo, id_produto, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador)
VALUES ('Produto 3 com 10%', 'PRODUTO', 3, 'PERCENTUAL', 10.00, @agora - INTERVAL 1 DAY, @agora + INTERVAL 1 DAY, 1);
SET @p6 = LAST_INSERT_ID();

-- ===== Vigência: consulta da promoção aplicável (a que usa idx_promocao_vigencia) =====
SET @vigentes = 'SELECT COUNT(*) INTO @adega_t_n FROM promocao pr
  WHERE pr.id_promocao >= ? AND pr.ativo = 1 AND pr.inicio_vigencia <= ? AND pr.fim_vigencia > ?
    AND ((pr.alvo = ''PRODUTO'' AND pr.id_produto = ?)
      OR (pr.alvo = ''CATEGORIA'' AND pr.id_categoria = (SELECT id_categoria FROM tbl_produto WHERE id_produto = ?)))';
PREPARE adega_t_vig FROM @vigentes;

SET @prod = 1;
EXECUTE adega_t_vig USING @p1, @agora, @agora, @prod, @prod;
SELECT COUNT(*) INTO @cat1_tem_p2 FROM tbl_produto WHERE id_produto = 1 AND id_categoria = @cat6;
CALL adega_t_igual('Vigência: produto 1 agora = só P1 (+ P2 se for da mesma categoria do 6)', 1 + @cat1_tem_p2, @adega_t_n);
SET @prod = 6;
EXECUTE adega_t_vig USING @p1, @agora, @agora, @prod, @prod;
CALL adega_t_igual('Vigência: produto 6 agora = P2 (promoção por categoria)', 1, @adega_t_n);
SET @prod = 1; SET @amanha = @agora + INTERVAL 1 DAY + INTERVAL 1 HOUR;
EXECUTE adega_t_vig USING @p1, @amanha, @amanha, @prod, @prod;
CALL adega_t_igual('Vigência: produto 1 amanhã = só P4 (P1 venceu, P3 vencida, P5 inativa)', 1 + @cat1_tem_p2, @adega_t_n);
SET @ontem2 = @agora - INTERVAL 2 DAY;
EXECUTE adega_t_vig USING @p1, @ontem2, @ontem2, @prod, @prod;
CALL adega_t_igual('Vigência: produto 1 há 2 dias = só P3', 1, @adega_t_n);
SET @fim_p1 = @agora + INTERVAL 1 DAY;
EXECUTE adega_t_vig USING @p1, @fim_p1, @fim_p1, @prod, @prod;
-- Nesse instante P1 acaba e P4 começa: o semiaberto garante que só uma das duas vale.
CALL adega_t_igual('Vigência: no fim de P1 (= início de P4) só P4 vale (intervalo semiaberto)', 1 + @cat1_tem_p2, @adega_t_n);
DEALLOCATE PREPARE adega_t_vig;

-- ===== CHECKs da promoção =====
SET @pr = 'INSERT INTO promocao (nome, alvo, id_produto, id_categoria, tipo_beneficio, valor, inicio_vigencia, fim_vigencia, id_funcionario_criador) VALUES (';
SET @vig = '''2030-01-01 00:00:00'',''2030-01-31 00:00:00'',1)';
CALL adega_t_rejeita('Promoção: valor 0 é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''VALOR'',0,', @vig));
CALL adega_t_rejeita('Promoção: valor negativo é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''VALOR'',-1,', @vig));
CALL adega_t_rejeita('Promoção: percentual acima de 100 é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''PERCENTUAL'',100.01,', @vig));
CALL adega_t_aceita('Promoção: percentual de 100 é aceito',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''PERCENTUAL'',100,', @vig));
CALL adega_t_aceita('Promoção: VALOR acima de 100 (R$) é aceito',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''VALOR'',150,', @vig));
CALL adega_t_rejeita('Promoção: fim igual ao início é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''VALOR'',1,''2030-01-01 00:00:00'',''2030-01-01 00:00:00'',1)'));
CALL adega_t_rejeita('Promoção: fim antes do início é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''VALOR'',1,''2030-01-31 00:00:00'',''2030-01-01 00:00:00'',1)'));
CALL adega_t_rejeita('Promoção: alvo PRODUTO sem id_produto é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',NULL,NULL,''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: alvo PRODUTO com categoria também é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,', @cat6, ',''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: alvo CATEGORIA sem id_categoria é rejeitado',
    CONCAT(@pr, '''X'',''CATEGORIA'',NULL,NULL,''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: alvo CATEGORIA com produto também é rejeitado',
    CONCAT(@pr, '''X'',''CATEGORIA'',1,', @cat6, ',''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: alvo desconhecido é rejeitado',
    CONCAT(@pr, '''X'',''LOJA'',NULL,NULL,''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: tipo de benefício desconhecido é rejeitado',
    CONCAT(@pr, '''X'',''PRODUTO'',1,NULL,''BRINDE'',1,', @vig));
CALL adega_t_rejeita('Promoção: nome vazio é rejeitado',
    CONCAT(@pr, '''   '',''PRODUTO'',1,NULL,''VALOR'',1,', @vig));
CALL adega_t_rejeita('Promoção: produto inexistente é rejeitado (FK)',
    CONCAT(@pr, '''X'',''PRODUTO'',999999,NULL,''VALOR'',1,', @vig));

-- ===== Venda com promoção no item; desconto manual sobre o subtotal já promocional =====
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total)
VALUES ('VENDA', 'PIX', 1, 2, 2, NULL, 0, NULL);
SET @venda = LAST_INSERT_ID();
SET @ie = CONCAT('INSERT INTO item_evento (id_evento,id_produto,quantidade,preco_cheio,preco_unitario,subtotal_item,desconto_promocao,id_promocao) VALUES (', @venda, ',');

CALL adega_t_rejeita('Item: desconto da linha diferente de quantidade x (cheio - unitário) é rejeitado',
    CONCAT(@ie, '5,3,10.00,8.00,24.00,5.00,', @p1, ')'));
CALL adega_t_rejeita('Item: subtotal diferente de quantidade x unitário é rejeitado',
    CONCAT(@ie, '5,3,10.00,8.00,25.00,6.00,', @p1, ')'));
CALL adega_t_rejeita('Item: desconto > 0 sem id_promocao é rejeitado',
    CONCAT(@ie, '5,3,10.00,8.00,24.00,6.00,NULL)'));
CALL adega_t_rejeita('Item: preço unitário acima do cheio é rejeitado',
    CONCAT(@ie, '5,1,10.00,12.00,12.00,-2.00,', @p1, ')'));
CALL adega_t_rejeita('Item: sem preço cheio mas com desconto é rejeitado',
    CONCAT(@ie, '5,3,NULL,8.00,24.00,6.00,', @p1, ')'));
CALL adega_t_rejeita('Item: sem preço cheio mas com promoção é rejeitado',
    CONCAT(@ie, '5,3,NULL,8.00,24.00,0,', @p1, ')'));
CALL adega_t_rejeita('Item: preço cheio sem preço unitário é rejeitado',
    CONCAT(@ie, '5,3,10.00,NULL,NULL,0,NULL)'));

-- Produto 1: 3 x R$ 10,00 com P1 (R$ 2 por unidade) = 3 x 8,00 = 24,00; desconto da linha 6,00.
CALL adega_t_aceita('Item: promoção por produto (VALOR) é aceita',
    CONCAT(@ie, '1,3,10.00,8.00,24.00,6.00,', @p1, ')'));
-- Produto 6: 2 x R$ 5,00 com P2 (categoria, R$ 1 por unidade) = 2 x 4,00 = 8,00; desconto 2,00.
CALL adega_t_aceita('Item: promoção por categoria é aceita',
    CONCAT(@ie, '6,2,5.00,4.00,8.00,2.00,', @p2, ')'));
-- Produto 3: 2 x R$ 9,99 com P6 (10% = 0,999 arredondado para 1,00 por unidade) = 2 x 8,99 = 17,98; desconto 2,00.
CALL adega_t_aceita('Item: promoção percentual (desconto por unidade arredondado) é aceita',
    CONCAT(@ie, '3,2,9.99,8.99,17.98,2.00,', @p6, ')'));
-- Produto 4: sem promoção, preço cheio = unitário.
CALL adega_t_aceita('Item: sem promoção (cheio = unitário, desconto 0) é aceito',
    CONCAT(@ie, '4,1,45.00,45.00,45.00,0,NULL)'));
-- Produto 2: inserção do back-end atual (só colunas antigas) continua aceita.
CALL adega_t_aceita('Item: inserção no formato antigo (sem colunas novas) continua aceita',
    CONCAT('INSERT INTO item_evento (id_evento,id_produto,quantidade,preco_unitario,subtotal_item) VALUES (', @venda, ',2,2,6.00,12.00)'));

CALL adega_t_igual('Item antigo: preco_cheio NULL e desconto_promocao 0 (vale como sem promoção)', 1,
    (SELECT COUNT(*) FROM item_evento WHERE id_evento = @venda AND id_produto = 2
       AND preco_cheio IS NULL AND desconto_promocao = 0 AND id_promocao IS NULL));
CALL adega_t_igual('Venda: soma dos descontos de promoção = 10,00', 10.00,
    (SELECT SUM(desconto_promocao) FROM item_evento WHERE id_evento = @venda));

-- subtotal = soma dos subtotal_item já promocionais (24 + 8 + 17,98 + 45 + 12 = 106,98); desconto manual de 6,98.
UPDATE tbl_evento e
JOIN (SELECT id_evento, SUM(subtotal_item) AS soma FROM item_evento WHERE id_evento = @venda GROUP BY id_evento) x
  ON x.id_evento = e.id_evento
SET e.subtotal = x.soma, e.desconto_tipo = 'VALOR', e.desconto_valor = 6.98, e.total = x.soma - 6.98,
    e.id_funcionario_desconto = 1;
CALL adega_t_igual('Venda: subtotal = soma dos itens já promocionais (106,98)', 106.98,
    (SELECT subtotal FROM tbl_evento WHERE id_evento = @venda));
CALL adega_t_igual('Venda: total = subtotal - desconto manual (100,00)', 100.00,
    (SELECT total FROM tbl_evento WHERE id_evento = @venda));
CALL adega_t_rejeita('Venda: chk_evento_total continua rejeitando total incoerente',
    CONCAT('UPDATE tbl_evento SET total = 101.00 WHERE id_evento = ', @venda));

-- Promoção usada em venda não pode ser apagada (FK); desativar continua possível.
CALL adega_t_rejeita('Promoção usada em item não pode ser apagada (FK)',
    CONCAT('DELETE FROM promocao WHERE id_promocao = ', @p1));
CALL adega_t_aceita('Promoção usada em item pode ser desativada',
    CONCAT('UPDATE promocao SET ativo = 0 WHERE id_promocao = ', @p1));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP PROCEDURE IF EXISTS adega_t_checksum_numeros;
DROP PROCEDURE IF EXISTS adega_t_checksum_promocao_itens;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
