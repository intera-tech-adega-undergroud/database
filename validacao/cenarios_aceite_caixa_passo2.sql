-- Cenários de aceite do passo 2 do caixa (migration 011): sangria, entrada adicional, devolução em dinheiro,
-- cancelamento de venda e cancelamento de dose.
--
-- ATENÇÃO: a PARTE 1 APLICA a migration 011 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 011 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_caixa_passo2.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 1 e 2 e produtos 1, 5 e 8 dos dados de exemplo.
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

-- Assinatura do schema tocado pela 011: CHECKs das três tabelas, tipo de movimento_volume.tipo e colunas da view.
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT GROUP_CONCAT(CONCAT(cc.CONSTRAINT_NAME, ''='', cc.CHECK_CLAUSE) ORDER BY cc.CONSTRAINT_NAME SEPARATOR ''|'')
     FROM information_schema.CHECK_CONSTRAINTS cc
     JOIN information_schema.TABLE_CONSTRAINTS tc
       ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
     WHERE cc.CONSTRAINT_SCHEMA = DATABASE()
       AND tc.TABLE_NAME IN (''tbl_evento'', ''movimento_caixa'', ''movimento_volume'')),
    (SELECT COLUMN_TYPE FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''movimento_volume'' AND COLUMN_NAME = ''tipo''),
    (SELECT GROUP_CONCAT(COLUMN_NAME ORDER BY ORDINAL_POSITION)
     FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''vw_caixa_resumo'')))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 011 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/011_caixa_movimentos_e_cancelamento.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/011_caixa_movimentos_e_cancelamento.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 011 não altera o schema', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));
CALL adega_t_igual('Idempotência: nenhuma procedure auxiliar adega_mig_* ficou no banco', 0,
    (SELECT COUNT(*) FROM information_schema.ROUTINES
     WHERE ROUTINE_SCHEMA = DATABASE() AND ROUTINE_NAME LIKE 'adega\_mig\_%'));
CALL adega_t_igual('Schema: CHECKs novos da 011 existem (cancelamento, motivo, vínculo da devolução)', 3,
    (SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_TYPE = 'CHECK'
       AND CONSTRAINT_NAME IN ('chk_evento_cancelamento_completo', 'chk_movimento_caixa_motivo',
                               'chk_movimento_caixa_evento')));
CALL adega_t_igual('Schema: CHECK de sentido do ml aceita CANCELAMENTO', 1,
    (SELECT COUNT(*) FROM information_schema.CHECK_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE() AND CONSTRAINT_NAME = 'chk_movimento_volume_sentido'
       AND CHECK_CLAUSE LIKE '%CANCELAMENTO%'));
CALL adega_t_igual('Schema: movimento_volume.tipo tem o valor CANCELAMENTO', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'movimento_volume' AND COLUMN_NAME = 'tipo'
       AND COLUMN_TYPE LIKE '%''CANCELAMENTO''%'));
CALL adega_t_igual('Schema: view tem recebimentos_eletronicos_cancelados', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vw_caixa_resumo'
       AND COLUMN_NAME = 'recebimentos_eletronicos_cancelados'));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

INSERT INTO caixa (id_funcionario_responsavel, fundo_inicial) VALUES (2, 100.00);
SET @caixa = LAST_INSERT_ID();

-- Venda A: R$ 30 em dinheiro (cliente deu R$ 50, troco R$ 20).
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'DINHEIRO', 1, 2, 2, 30.00, 0, 30.00, @caixa);
SET @va = LAST_INSERT_ID();
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES (@va, 1, 3, 10.00, 30.00);
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco)
SELECT @va, id_forma_pagamento, 50, 30, 20 FROM dmsao_forma_pagamento WHERE codigo = 'DINHEIRO';

-- Venda B: 1 dose (produto 8, garrafa do produto 5) por R$ 20 no Pix.
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'PIX', 1, 2, 2, 20.00, 0, 20.00, @caixa);
SET @vb = LAST_INSERT_ID();
INSERT INTO item_evento (id_evento, id_produto, quantidade, preco_unitario, subtotal_item) VALUES (@vb, 8, 1, 20.00, 20.00);
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco)
SELECT @vb, id_forma_pagamento, 20, 20, 0 FROM dmsao_forma_pagamento WHERE codigo = 'PIX';

INSERT INTO tbl_unidade_bebida (ml_inicial, ml_atual, status, id_produto, aberta_em) VALUES (1000, 950, 'ABERTO', 5, NOW());
SET @garrafa = LAST_INSERT_ID();
INSERT INTO movimento_volume (id_unidade_bebida, tipo, ml_delta, ml_anterior, ml_posterior, id_produto_vendido, id_evento, id_funcionario)
VALUES (@garrafa, 'VENDA', -50, 1000, 950, 8, @vb, 2);

-- ===== Movimentações do caixa =====
CALL adega_t_rejeita('Caixa: devolução em dinheiro sem venda de origem é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario) VALUES (', @caixa, ',''DEVOLUCAO_DINHEIRO'',5,''Devolução'',2)'));
CALL adega_t_rejeita('Caixa: sangria ligada a uma venda é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_evento) VALUES (', @caixa, ',''SANGRIA'',5,''Cofre'',1,', @va, ')'));
CALL adega_t_rejeita('Caixa: entrada adicional ligada a uma venda é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_evento) VALUES (', @caixa, ',''ENTRADA_ADICIONAL'',5,''Troco'',1,', @va, ')'));
CALL adega_t_rejeita('Caixa: movimentação com motivo em branco é rejeitada',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario) VALUES (', @caixa, ',''SANGRIA'',5,''   '',1)'));
CALL adega_t_aceita('Caixa: sangria de R$ 10 com motivo é aceita',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario) VALUES (', @caixa, ',''SANGRIA'',10,''Retirada para o cofre'',1)'));
CALL adega_t_aceita('Caixa: entrada adicional de R$ 5 com motivo é aceita',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario) VALUES (', @caixa, ',''ENTRADA_ADICIONAL'',5,''Reforço de troco'',1)'));

-- ===== Cancelamento de venda =====
CALL adega_t_rejeita('Cancelamento: sem autor e sem motivo é rejeitado',
    CONCAT('UPDATE tbl_evento SET status=''CANCELADA'', cancelado_em=NOW() WHERE id_evento=', @va));
CALL adega_t_rejeita('Cancelamento: com motivo em branco é rejeitado',
    CONCAT('UPDATE tbl_evento SET status=''CANCELADA'', cancelado_em=NOW(), id_funcionario_cancelamento=1, motivo_cancelamento=''  '' WHERE id_evento=', @va));
CALL adega_t_rejeita('Cancelamento: venda CONCLUIDA com dados de cancelamento é rejeitada',
    CONCAT('UPDATE tbl_evento SET motivo_cancelamento=''Teste'' WHERE id_evento=', @va));
CALL adega_t_aceita('Cancelamento: venda A com data, autor e motivo é aceito',
    CONCAT('UPDATE tbl_evento SET status=''CANCELADA'', cancelado_em=NOW(), id_funcionario_cancelamento=1, motivo_cancelamento=''Cliente desistiu'' WHERE id_evento=', @va));
CALL adega_t_aceita('Cancelamento: devolução de R$ 30 em dinheiro ligada à venda A é aceita',
    CONCAT('INSERT INTO movimento_caixa (id_caixa,tipo,valor,motivo,id_funcionario,id_evento) VALUES (', @caixa, ',''DEVOLUCAO_DINHEIRO'',30,''Cancelamento da venda'',1,', @va, ')'));
CALL adega_t_aceita('Cancelamento: itens da venda A voltam ao estoque (CANCELAMENTO +3)',
    CONCAT('INSERT INTO movimento_estoque (id_produto,tipo,quantidade_delta,saldo_anterior,saldo_posterior,id_evento,id_funcionario) VALUES (1,''CANCELAMENTO'',3,7,10,', @va, ',1)'));

-- ===== Cancelamento de dose (D-B): ml volta para a garrafa =====
CALL adega_t_aceita('Cancelamento: venda B (dose no Pix) com data, autor e motivo é aceito',
    CONCAT('UPDATE tbl_evento SET status=''CANCELADA'', cancelado_em=NOW(), id_funcionario_cancelamento=1, motivo_cancelamento=''Erro de digitação'' WHERE id_evento=', @vb));
CALL adega_t_rejeita('Dose: CANCELAMENTO sem venda de origem é rejeitado',
    CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_funcionario) VALUES (', @garrafa, ',''CANCELAMENTO'',50,950,1000,1)'));
CALL adega_t_rejeita('Dose: CANCELAMENTO com ml negativo é rejeitado',
    CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_evento,id_funcionario) VALUES (', @garrafa, ',''CANCELAMENTO'',-50,950,900,', @vb, ',1)'));
CALL adega_t_rejeita('Dose: CANCELAMENTO com ml zero é rejeitado',
    CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_evento,id_funcionario) VALUES (', @garrafa, ',''CANCELAMENTO'',0,950,950,', @vb, ',1)'));
CALL adega_t_aceita('Dose: CANCELAMENTO de +50 ml ligado à venda B é aceito',
    CONCAT('INSERT INTO movimento_volume (id_unidade_bebida,tipo,ml_delta,ml_anterior,ml_posterior,id_evento,id_funcionario,motivo) VALUES (', @garrafa, ',''CANCELAMENTO'',50,950,1000,', @vb, ',1,''Erro de digitação'')'));
UPDATE tbl_unidade_bebida SET ml_atual = 1000 WHERE id_unidade_bebida = @garrafa;
CALL adega_t_igual('Dose: saldo da garrafa bate com o razão (1000 + soma das movimentações)', 1000,
    (SELECT 1000 + SUM(ml_delta) FROM movimento_volume WHERE id_unidade_bebida = @garrafa));

-- ===== Resumo do caixa (D-C) =====
-- esperado = 100 (fundo) + 30 (dinheiro líquido da venda A) + 5 (entrada) - 10 (sangria) - 30 (devolução) = 95
CALL adega_t_igual('Resumo: dinheiro esperado após cancelamento com devolução', 95.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Resumo: recebimento em dinheiro da venda cancelada continua somado (estorno via devolução)', 30.00,
    (SELECT recebimentos_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Resumo: eletrônicos (todas as vendas) mantêm o significado anterior', 20.00,
    (SELECT recebimentos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Resumo: Pix/cartão de vendas canceladas aparece separado', 20.00,
    (SELECT recebimentos_eletronicos_cancelados FROM vw_caixa_resumo WHERE id_caixa = @caixa));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado <> 'PASS') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado <> 'PASS'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_rejeita;
DROP PROCEDURE IF EXISTS adega_t_aceita;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
