-- Cenários de aceite da devolução parcial (migration 012): devolucao, devolucao_item, movimento_caixa.id_devolucao,
-- movimento_estoque DEVOLUCAO e vw_caixa_resumo.estornos_eletronicos.
--
-- PRÉ-REQUISITO: migration 011 já aplicada (rode antes validacao/cenarios_aceite_caixa_passo2.sql).
-- ATENÇÃO: a PARTE 1 APLICA a migration 012 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 012 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_devolucao_parcial.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 2 e 3 e produtos 1 e 10 dos dados de exemplo.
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

CALL adega_t_igual('Pré-requisito: migration 011 aplicada (chk_movimento_caixa_evento existe)', 1,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_NAME = 'chk_movimento_caixa_evento'));

-- Assinatura do schema tocado pela 012: colunas, constraints, CHECKs e índices das tabelas + colunas da view.
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', COLUMN_NAME, '':'', COLUMN_TYPE, '':'', IS_NULLABLE)
                         ORDER BY TABLE_NAME, ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME IN (''devolucao'', ''devolucao_item'', ''movimento_caixa'', ''movimento_estoque'', ''vw_caixa_resumo'')),
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', CONSTRAINT_NAME, '':'', CONSTRAINT_TYPE)
                         ORDER BY TABLE_NAME, CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE()
       AND TABLE_NAME IN (''devolucao'', ''devolucao_item'', ''movimento_caixa'', ''movimento_estoque'')),
    (SELECT GROUP_CONCAT(CONCAT(cc.CONSTRAINT_NAME, ''='', cc.CHECK_CLAUSE) ORDER BY cc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.CHECK_CONSTRAINTS cc
     JOIN information_schema.TABLE_CONSTRAINTS tc
       ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
     WHERE cc.CONSTRAINT_SCHEMA = DATABASE()
       AND tc.TABLE_NAME IN (''devolucao'', ''devolucao_item'', ''movimento_caixa'', ''movimento_estoque'')),
    (SELECT GROUP_CONCAT(CONCAT(TABLE_NAME, ''.'', INDEX_NAME, ''.'', SEQ_IN_INDEX, ''.'', COLUMN_NAME)
                         ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX SEPARATOR ''|'')
     FROM information_schema.STATISTICS
     WHERE TABLE_SCHEMA = DATABASE()
       AND TABLE_NAME IN (''devolucao'', ''devolucao_item'', ''movimento_caixa'', ''movimento_estoque''))))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 012 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/012_devolucao_parcial.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/012_devolucao_parcial.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 012 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));
CALL adega_t_igual('Schema: tabelas devolucao e devolucao_item existem', 2,
    (SELECT COUNT(*) FROM information_schema.TABLES
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN ('devolucao', 'devolucao_item')));
CALL adega_t_igual('Schema: movimento_caixa.id_devolucao com FK e CHECK', 2,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_caixa'
       AND CONSTRAINT_NAME IN ('fk_movimento_caixa_devolucao', 'chk_movimento_caixa_devolucao')));
CALL adega_t_igual('Schema: movimento_estoque.tipo tem o valor DEVOLUCAO', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_estoque' AND COLUMN_NAME = 'tipo'
       AND COLUMN_TYPE LIKE '%''DEVOLUCAO''%'));
CALL adega_t_igual('Schema: view tem estornos_eletronicos e mantém recebimentos_eletronicos_cancelados', 2,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vw_caixa_resumo'
       AND COLUMN_NAME IN ('estornos_eletronicos', 'recebimentos_eletronicos_cancelados')));

-- =====================================================================================
-- PARTE 2: regras (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

SET @f_dinheiro = (SELECT id_forma_pagamento FROM dmsao_forma_pagamento WHERE codigo = 'DINHEIRO');
SET @f_pix      = (SELECT id_forma_pagamento FROM dmsao_forma_pagamento WHERE codigo = 'PIX');
SET @f_credito  = (SELECT id_forma_pagamento FROM dmsao_forma_pagamento WHERE codigo = 'CREDITO');
SET @f_fiado    = (SELECT id_forma_pagamento FROM dmsao_forma_pagamento WHERE codigo = 'FIADO');

-- Caixa A (venda) e caixa B (outro operador, onde parte das devoluções é feita).
INSERT INTO caixa (id_funcionario_responsavel, fundo_inicial) VALUES (2, 100.00);
SET @caixa_a = LAST_INSERT_ID();
INSERT INTO caixa (id_funcionario_responsavel, fundo_inicial) VALUES (3, 50.00);
SET @caixa_b = LAST_INSERT_ID();

-- Venda V no caixa A: 3 x produto 1 (R$ 10) + 2 x produto 10 (R$ 14) = R$ 58; R$ 30 em dinheiro + R$ 28 no Pix.
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'MISTO', 1, 2, 2, 58.00, 0, 58.00, @caixa_a);
SET @v = LAST_INSERT_ID();
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES
(@v, 1, 3, 10.00, 30.00), (@v, 10, 2, 14.00, 28.00);
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES
(@v, @f_dinheiro, 30, 30, 0), (@v, @f_pix, 28, 28, 0);

-- ===== Regras de linha (CHECK, NOT NULL, FK) =====
CALL adega_t_rejeita('Devolução: motivo em branco é rejeitado',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,', @f_dinheiro, ','' '',10)'));
CALL adega_t_rejeita('Devolução: valor_total negativo é rejeitado',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,', @f_dinheiro, ',''Teste'',-1)'));
CALL adega_t_rejeita('Devolução: sem venda de origem é rejeitada',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (NULL,', @caixa_a, ',2,', @f_dinheiro, ',''Teste'',10)'));
CALL adega_t_rejeita('Devolução: forma de reembolso inexistente é rejeitada',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,999999,''Teste'',10)'));

-- ===== D1: R$ 10 em dinheiro, feita no caixa B (diferente do caixa da venda); item volta ao estoque =====
CALL adega_t_aceita('D1: devolução em caixa diferente do da venda é aceita',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_b, ',3,', @f_dinheiro, ',''Cliente devolveu 1 unidade'',10)'));
SET @d1 = LAST_INSERT_ID();

CALL adega_t_rejeita('Item: quantidade zero é rejeitada',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor,retorna_estoque) VALUES (', @d1, ',1,0,10,1)'));
CALL adega_t_rejeita('Item: valor negativo é rejeitado',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor,retorna_estoque) VALUES (', @d1, ',1,1,-10,1)'));
CALL adega_t_rejeita('Item: retorna_estoque fora de 0/1 é rejeitado',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor,retorna_estoque) VALUES (', @d1, ',1,1,10,2)'));
CALL adega_t_rejeita('Item: retorna_estoque não informado é rejeitado (sem padrão)',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor) VALUES (', @d1, ',1,1,10)'));
CALL adega_t_aceita('D1: item (1 x produto 1, R$ 10, volta ao estoque) é aceito',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor,retorna_estoque) VALUES (', @d1, ',1,1,10,1)'));

CALL adega_t_rejeita('Caixa: sangria ligada a uma devolução é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_devolucao) VALUES (', @caixa_b, ',''SANGRIA'',10,''Teste'',3,', @d1, ')'));
CALL adega_t_rejeita('Caixa (D-A): devolução em dinheiro com id_devolucao mas sem venda é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_devolucao) VALUES (', @caixa_b, ',''DEVOLUCAO_DINHEIRO'',10,''Teste'',3,', @d1, ')'));
CALL adega_t_rejeita('Caixa: id_devolucao inexistente é rejeitado',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_evento,id_devolucao) VALUES (', @caixa_b, ',''DEVOLUCAO_DINHEIRO'',10,''Teste'',3,', @v, ',999999)'));
CALL adega_t_aceita('D1: dinheiro devolvido no caixa B, ligado à venda e à devolução, é aceito',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_evento,id_devolucao) VALUES (', @caixa_b, ',''DEVOLUCAO_DINHEIRO'',10,''Devolução parcial'',3,', @v, ',', @d1, ')'));
CALL adega_t_aceita('D1: item volta ao estoque (movimento DEVOLUCAO +1)',
    CONCAT('INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior,id_evento,id_funcionario,motivo) VALUES (1,''DEVOLUCAO'',1,7,8,', @v, ',3,''Devolução parcial'')'));

-- ===== D2: R$ 28 no Pix (caixa A); mesmo produto em duas linhas: 1 volta ao estoque, 1 avariado =====
CALL adega_t_aceita('D2: devolução com reembolso no Pix é aceita',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,', @f_pix, ',''Produto com defeito'',28)'));
SET @d2 = LAST_INSERT_ID();
CALL adega_t_aceita('D2: mesmo produto em duas linhas (uma volta ao estoque, outra não) é aceito',
    CONCAT('INSERT INTO devolucao_item (id_devolucao,id_produto,quantidade,valor,retorna_estoque) VALUES (', @d2, ',10,1,14,1), (', @d2, ',10,1,14,0)'));
CALL adega_t_aceita('D2: só a unidade que volta entra no estoque (DEVOLUCAO +1)',
    CONCAT('INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior,id_evento,id_funcionario,motivo) VALUES (10,''DEVOLUCAO'',1,5,6,', @v, ',2,''Devolução parcial'')'));

-- ===== D3: R$ 10 no crédito (caixa A) e D4: R$ 10 abatido no fiado (caixa B) =====
CALL adega_t_aceita('D3: devolução com reembolso no cartão de crédito é aceita',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,', @f_credito, ',''Troca de ideia'',10)'));
SET @d3 = LAST_INSERT_ID();
INSERT INTO devolucao_item (id_devolucao, id_produto, quantidade, valor, retorna_estoque) VALUES (@d3, 1, 1, 10.00, 1);
CALL adega_t_aceita('D4: devolução com reembolso no fiado é aceita',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_b, ',3,', @f_fiado, ',''Abatimento no fiado'',10)'));
SET @d4 = LAST_INSERT_ID();
INSERT INTO devolucao_item (id_devolucao, id_produto, quantidade, valor, retorna_estoque) VALUES (@d4, 1, 1, 10.00, 1);

-- ===== Venda e resumo do caixa =====
CALL adega_t_igual('Venda: continua CONCLUIDA após devoluções parciais', 1,
    (SELECT COUNT(*) FROM tbl_evento WHERE id_evento = @v AND status = 'CONCLUIDA'));
CALL adega_t_igual('Resumo A: esperado não muda (100 + 30; nenhum dinheiro devolvido no A)', 130.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa_a));
CALL adega_t_igual('Resumo A: recebimentos eletrônicos não mudam', 28.00,
    (SELECT recebimentos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa_a));
CALL adega_t_igual('Resumo A: estornos eletrônicos = Pix 28 + crédito 10', 38.00,
    (SELECT estornos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa_a));
CALL adega_t_igual('Resumo B: esperado = 50 - 10 devolvidos em dinheiro', 40.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa_b));
CALL adega_t_igual('Resumo B: fiado não entra em estornos eletrônicos', 0.00,
    (SELECT estornos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa_b));

-- ===== Regras do SERVIÇO (o banco não barra; as consultas abaixo são a conferência) =====
CALL adega_t_igual('Conferência: nenhuma devolução válida com soma dos itens ≠ valor_total', 0,
    (SELECT COUNT(*) FROM devolucao d
     LEFT JOIN (SELECT id_devolucao, SUM(valor) AS soma FROM devolucao_item GROUP BY id_devolucao) i
            ON i.id_devolucao = d.id_devolucao
     WHERE d.id_evento = @v AND COALESCE(i.soma, 0) <> d.valor_total));
CALL adega_t_igual('Conferência: nada devolvido acima do vendido (produto 1: 3 de 3)', 0,
    (SELECT COUNT(*) FROM (
        SELECT d.id_evento, di.id_produto, SUM(di.quantidade) AS devolvido
        FROM devolucao d JOIN devolucao_item di ON di.id_devolucao = d.id_devolucao
        WHERE d.id_evento = @v
        GROUP BY d.id_evento, di.id_produto) x
     JOIN item_evento ie ON ie.id_evento = x.id_evento AND ie.id_produto = x.id_produto
     WHERE x.devolvido > ie.quantidade));

-- D5 inconsistente de propósito: valor_total 50 com itens somando 10, e produto 1 acima do vendido.
CALL adega_t_aceita('Limite do banco: soma ≠ valor_total e quantidade acima da vendida NÃO são barradas',
    CONCAT('INSERT INTO devolucao (id_evento,id_caixa,id_funcionario,id_forma_reembolso,motivo,valor_total) VALUES (', @v, ',', @caixa_a, ',2,', @f_pix, ',''Inconsistente'',50)'));
SET @d5 = LAST_INSERT_ID();
INSERT INTO devolucao_item (id_devolucao, id_produto, quantidade, valor, retorna_estoque) VALUES (@d5, 1, 10, 10.00, 0);
CALL adega_t_igual('Conferência: detecta a devolução com soma dos itens ≠ valor_total', 1,
    (SELECT COUNT(*) FROM devolucao d
     LEFT JOIN (SELECT id_devolucao, SUM(valor) AS soma FROM devolucao_item GROUP BY id_devolucao) i
            ON i.id_devolucao = d.id_devolucao
     WHERE d.id_evento = @v AND COALESCE(i.soma, 0) <> d.valor_total));
CALL adega_t_igual('Conferência: detecta produto devolvido acima do vendido', 1,
    (SELECT COUNT(*) FROM (
        SELECT d.id_evento, di.id_produto, SUM(di.quantidade) AS devolvido
        FROM devolucao d JOIN devolucao_item di ON di.id_devolucao = d.id_devolucao
        WHERE d.id_evento = @v
        GROUP BY d.id_evento, di.id_produto) x
     JOIN item_evento ie ON ie.id_evento = x.id_evento AND ie.id_produto = x.id_produto
     WHERE x.devolvido > ie.quantidade));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
