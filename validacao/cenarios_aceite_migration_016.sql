-- Cenários de aceite da migration 016: recebimento de fiado (tbl_evento tipo RECEBIMENTO) na vw_caixa_resumo.
-- Colunas atuais de recebimento passam a contar só VENDA; colunas novas recebimentos_fiado_dinheiro e
-- recebimentos_fiado_eletronicos; esperado = fundo + recebimentos_dinheiro + recebimentos_fiado_dinheiro
-- + entradas - sangrias - devoluções.
--
-- PRÉ-REQUISITO: migration 012 já aplicada (view com estornos_eletronicos).
-- ATENÇÃO: a PARTE 1 APLICA a migration 016 (duas vezes, para provar a idempotência). DDL não tem ROLLBACK:
-- depois de rodar este arquivo, a 016 fica aplicada no banco. A PARTE 2 roda numa transação com ROLLBACK.
--
-- Execute a partir da RAIZ do repositório database (o SOURCE abaixo usa caminho relativo):
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_migration_016.sql"
-- Todas as linhas finais devem mostrar PASS. Usa funcionários 1 e 2 e cliente 2 dos dados de exemplo.
--
-- BASE COM USO: antes de aplicar a 016, o arquivo conta (na base inteira, sem corte por id) os eventos que não são
-- VENDA com caixa e pagamento (ex.: RECEBIMENTO de fiado lançado pelo sistema). Na view antiga (011/012) esses
-- pagamentos entram em recebimentos_dinheiro/recebimentos_eletronicos; a 016 os tira de lá DE PROPÓSITO. Por isso,
-- se a contagem for > 0, os dois cenários "Dados: nenhum evento não VENDA..." e "Dados atuais: colunas antigas da
-- view idênticas..." saem como "PASS (N/A: base já tem RECEBIMENTO em caixa; validado em base limpa)".
-- Não dá para usar "a 016 já está aplicada" como atalho: no scripts/aplicar-migrations.ps1 os cenários do passo 2 e
-- da devolução parcial reaplicam a 011 e a 012, que recriam a view sem as colunas da 016, antes deste arquivo rodar.
-- Em base sem esses eventos (seed limpo), os dois cenários valem normalmente. Pré-requisito da 012, idempotência,
-- schema da view e toda a PARTE 2 valem SEMPRE.
USE adega_underground;
SET NAMES utf8mb4;
SET SESSION group_concat_max_len = 1000000;

DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
CREATE TEMPORARY TABLE adega_t_resultado (cenario VARCHAR(120), resultado VARCHAR(120)) ENGINE=MEMORY;

DELIMITER $$
DROP PROCEDURE IF EXISTS adega_t_igual$$
CREATE PROCEDURE adega_t_igual(IN p_nome VARCHAR(120), IN p_esperado DECIMAL(12,2), IN p_obtido DECIMAL(12,2))
BEGIN
    INSERT INTO adega_t_resultado VALUES (p_nome, IF(p_esperado <=> p_obtido, 'PASS', CONCAT('FAIL (obtido=', IFNULL(p_obtido,'NULL'), ')')));
END$$

-- Igual a adega_t_igual, mas só quando p_aplica = 1; senão registra PASS com o motivo de "não se aplica".
DROP PROCEDURE IF EXISTS adega_t_igual_ou_na$$
CREATE PROCEDURE adega_t_igual_ou_na(IN p_nome VARCHAR(120), IN p_aplica INT, IN p_esperado DECIMAL(12,2), IN p_obtido DECIMAL(12,2))
BEGIN
    IF p_aplica = 1 THEN
        CALL adega_t_igual(p_nome, p_esperado, p_obtido);
    ELSE
        INSERT INTO adega_t_resultado VALUES (p_nome, 'PASS (N/A: base já tem RECEBIMENTO em caixa; validado em base limpa)');
    END IF;
END$$

-- Impressão digital das colunas que já existiam antes da 016 (linhas da view dos caixas que já existiam no início
-- deste arquivo, id_caixa <= p_corte_caixa, em ordem de caixa).
DROP PROCEDURE IF EXISTS adega_t_checksum_view$$
CREATE PROCEDURE adega_t_checksum_view(IN p_corte_caixa INT, OUT p_md5 CHAR(32))
BEGIN
    SELECT MD5(IFNULL(GROUP_CONCAT(CONCAT_WS('|', id_caixa, id_funcionario_responsavel, status,
                   IFNULL(aberto_em, 'N'), IFNULL(fechado_em, 'N'), fundo_inicial,
                   recebimentos_dinheiro, recebimentos_eletronicos, entradas_adicionais, sangrias,
                   devolucoes_dinheiro, valor_esperado_calculado, IFNULL(valor_contado, 'N'),
                   recebimentos_eletronicos_cancelados, estornos_eletronicos, IFNULL(diferenca_calculada, 'N'))
                   ORDER BY id_caixa SEPARATOR '#'), ''))
    INTO p_md5
    FROM vw_caixa_resumo
    WHERE id_caixa <= p_corte_caixa;
END$$
DELIMITER ;

CALL adega_t_igual('Pré-requisito: migration 012 aplicada (view tem estornos_eletronicos)', 1,
    (SELECT COUNT(*) FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vw_caixa_resumo' AND COLUMN_NAME = 'estornos_eletronicos'));

-- Contagem ANTES da 016, na base inteira (sem corte por id): eventos que não são VENDA, com caixa e pagamento.
-- Com 0 (seed limpo), a 016 não muda nenhum número das colunas antigas e os dois cenários "Dados" valem.
-- Com > 0 (base com uso), a 016 muda esses números de propósito: os dois cenários "Dados" ficam N/A (ver cabeçalho).
SELECT COUNT(*) INTO @adega_t_nao_venda FROM tbl_evento e JOIN evento_pagamento ep ON ep.id_evento = e.id_evento
WHERE e.id_caixa IS NOT NULL AND e.tipo <> 'VENDA';
SET @adega_t_dados_aplica = IF(@adega_t_nao_venda = 0, 1, 0);
SELECT CONCAT('Contagem antes da 016: ', @adega_t_nao_venda, ' pagamento(s) de evento não VENDA com caixa',
              IF(@adega_t_dados_aplica = 1, '', ' (base com uso: cenários "Dados" não se aplicam)')) AS contagem;
CALL adega_t_igual_ou_na('Dados: nenhum evento não VENDA com caixa e pagamento antes da 016',
    @adega_t_dados_aplica, 0, @adega_t_nao_venda);

SELECT IFNULL(MAX(id_caixa), 0) INTO @adega_t_corte_caixa FROM caixa;
CALL adega_t_checksum_view(@adega_t_corte_caixa, @adega_t_antes);

DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
CREATE TEMPORARY TABLE adega_t_assinatura (execucao INT, assinatura CHAR(32)) ENGINE=MEMORY;
SET @adega_t_sql_assinatura = '
INSERT INTO adega_t_assinatura
SELECT ?, MD5(CONCAT_WS(''#'',
    (SELECT VIEW_DEFINITION FROM information_schema.VIEWS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''vw_caixa_resumo''),
    (SELECT GROUP_CONCAT(CONCAT(COLUMN_NAME, '':'', COLUMN_TYPE) ORDER BY ORDINAL_POSITION SEPARATOR ''|'')
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ''vw_caixa_resumo'')))';
PREPARE adega_t_assinar FROM @adega_t_sql_assinatura;

-- =====================================================================================
-- PARTE 1: idempotência. Aplica a 016 duas vezes; a segunda execução não pode errar nem mudar nada.
-- (Se alguma execução der erro, o cliente mysql para aqui e as linhas de resultado não aparecem.)
-- =====================================================================================
SOURCE migrations/016_recebimento_fiado_no_caixa.sql
USE adega_underground;
SET @adega_t_exec = 1;
EXECUTE adega_t_assinar USING @adega_t_exec;

SOURCE migrations/016_recebimento_fiado_no_caixa.sql
USE adega_underground;
SET @adega_t_exec = 2;
EXECUTE adega_t_assinar USING @adega_t_exec;
DEALLOCATE PREPARE adega_t_assinar;

CALL adega_t_igual('Idempotência: 2ª execução da 016 não altera a view', 1,
    (SELECT COUNT(DISTINCT assinatura) FROM adega_t_assinatura));

CALL adega_t_checksum_view(@adega_t_corte_caixa, @adega_t_depois);
CALL adega_t_igual_ou_na('Dados atuais: colunas antigas da view idênticas antes e depois da 016',
    @adega_t_dados_aplica, 1, @adega_t_antes = @adega_t_depois);

CALL adega_t_igual('Schema: colunas da view com nomes e posições esperados (antigas + 2 novas no fim)', 1,
    (SELECT GROUP_CONCAT(COLUMN_NAME ORDER BY ORDINAL_POSITION) =
            'id_caixa,id_funcionario_responsavel,status,aberto_em,fechado_em,fundo_inicial,recebimentos_dinheiro,recebimentos_eletronicos,entradas_adicionais,sangrias,devolucoes_dinheiro,valor_esperado_calculado,valor_contado,recebimentos_eletronicos_cancelados,estornos_eletronicos,diferenca_calculada,recebimentos_fiado_dinheiro,recebimentos_fiado_eletronicos'
     FROM information_schema.COLUMNS
     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'vw_caixa_resumo'));

-- =====================================================================================
-- PARTE 2: regras de negócio (transação com ROLLBACK; nada fica gravado).
-- =====================================================================================
START TRANSACTION;

SELECT id_forma_pagamento INTO @f_din FROM dmsao_forma_pagamento WHERE codigo = 'DINHEIRO';
SELECT id_forma_pagamento INTO @f_pix FROM dmsao_forma_pagamento WHERE codigo = 'PIX';
SELECT id_forma_pagamento INTO @f_fiado FROM dmsao_forma_pagamento WHERE codigo = 'FIADO';

INSERT INTO caixa (id_funcionario_responsavel, fundo_inicial) VALUES (2, 100.00);
SET @caixa = LAST_INSERT_ID();

-- Venda 1: R$ 50 em dinheiro (recebeu R$ 60, troco R$ 10).
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'DINHEIRO', 1, 2, 2, 50.00, 0, 50.00, @caixa);
SET @v1 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@v1, @f_din, 60, 50, 10);

-- Venda 2: R$ 30 no Pix.
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'PIX', 1, 2, 2, 30.00, 0, 30.00, @caixa);
SET @v2 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@v2, @f_pix, 30, 30, 0);

-- Venda 3: R$ 70 no fiado do cliente 2 (não é dinheiro nem eletrônico).
INSERT INTO tbl_evento (tipo, forma_pagamento, pago, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario,
                        id_funcionario_executor, subtotal, desconto_valor, total, id_caixa)
VALUES ('VENDA', 'FIADO', 0, 2, 2, 2, 70.00, 0, 70.00, @caixa);
SET @v3 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@v3, @f_fiado, 70, 70, 0);

-- Recebimento 1: cliente 2 paga R$ 40 de fiado em dinheiro (entregou R$ 50, troco R$ 10).
INSERT INTO tbl_evento (tipo, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('RECEBIMENTO', 2, 2, 2, 40.00, 0, 40.00, @caixa);
SET @r1 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@r1, @f_din, 50, 40, 10);

-- Recebimento 2: cliente 2 paga R$ 25 de fiado no Pix.
INSERT INTO tbl_evento (tipo, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('RECEBIMENTO', 2, 2, 2, 25.00, 0, 25.00, @caixa);
SET @r2 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@r2, @f_pix, 25, 25, 0);

-- ===== Recebimento em dinheiro entra no esperado uma vez só; eletrônico fica separado =====
CALL adega_t_igual('Vendas: recebimentos_dinheiro = só a venda em dinheiro (50)', 50.00,
    (SELECT recebimentos_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Vendas: recebimentos_eletronicos = só a venda no Pix (30)', 30.00,
    (SELECT recebimentos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Fiado: recebimentos_fiado_dinheiro = 40 (líquido de troco)', 40.00,
    (SELECT recebimentos_fiado_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Fiado: recebimentos_fiado_eletronicos = 25 (separado das vendas)', 25.00,
    (SELECT recebimentos_fiado_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Esperado: 100 + 50 + 40 = 190 (fiado em dinheiro contado uma vez só)', 190.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Esperado: fórmula com as colunas da view bate com valor_esperado_calculado', 1,
    (SELECT valor_esperado_calculado = fundo_inicial + recebimentos_dinheiro + recebimentos_fiado_dinheiro
                                       + entradas_adicionais - sangrias - devolucoes_dinheiro
     FROM vw_caixa_resumo WHERE id_caixa = @caixa));

-- ===== Entradas e sangrias seguem iguais =====
INSERT INTO movimento_caixa (id_caixa, tipo, valor, motivo, id_funcionario) VALUES (@caixa, 'ENTRADA_ADICIONAL', 20, 'Troco', 1);
INSERT INTO movimento_caixa (id_caixa, tipo, valor, motivo, id_funcionario) VALUES (@caixa, 'SANGRIA', 10, 'Cofre', 1);
CALL adega_t_igual('Esperado: + entrada 20 - sangria 10 = 200', 200.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));

-- ===== Cancelamento de venda segue igual =====
UPDATE tbl_evento SET status = 'CANCELADA', cancelado_em = NOW(), id_funcionario_cancelamento = 1,
       motivo_cancelamento = 'Pix duplicado' WHERE id_evento = @v2;
CALL adega_t_igual('Cancelamento Pix: recebimentos_eletronicos continua 30 (como antes)', 30.00,
    (SELECT recebimentos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Cancelamento Pix: recebimentos_eletronicos_cancelados = 30', 30.00,
    (SELECT recebimentos_eletronicos_cancelados FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Cancelamento Pix: esperado em dinheiro não muda (200)', 200.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));

UPDATE tbl_evento SET status = 'CANCELADA', cancelado_em = NOW(), id_funcionario_cancelamento = 1,
       motivo_cancelamento = 'Cliente desistiu' WHERE id_evento = @v1;
INSERT INTO movimento_caixa (id_caixa, tipo, valor, motivo, id_funcionario, id_evento)
VALUES (@caixa, 'DEVOLUCAO_DINHEIRO', 50, 'Cancelamento da venda', 1, @v1);
CALL adega_t_igual('Cancelamento dinheiro: recebimentos_dinheiro continua 50 (como antes)', 50.00,
    (SELECT recebimentos_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Cancelamento dinheiro: devolucoes_dinheiro = 50', 50.00,
    (SELECT devolucoes_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Cancelamento dinheiro: esperado = 200 - 50 = 150', 150.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));

-- ===== Recebimento cancelado e recebimento na forma FIADO não entram =====
INSERT INTO tbl_evento (tipo, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('RECEBIMENTO', 2, 2, 2, 15.00, 0, 15.00, @caixa);
SET @r3 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@r3, @f_din, 15, 15, 0);
CALL adega_t_igual('Recebimento 15 em dinheiro: esperado = 165', 165.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));
UPDATE tbl_evento SET status = 'CANCELADA', cancelado_em = NOW(), id_funcionario_cancelamento = 1,
       motivo_cancelamento = 'Lançado errado' WHERE id_evento = @r3;
CALL adega_t_igual('Recebimento cancelado: sai de recebimentos_fiado_dinheiro (40)', 40.00,
    (SELECT recebimentos_fiado_dinheiro FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Recebimento cancelado: sai do esperado sem DEVOLUCAO_DINHEIRO (150)', 150.00,
    (SELECT valor_esperado_calculado FROM vw_caixa_resumo WHERE id_caixa = @caixa));

INSERT INTO tbl_evento (tipo, tbl_cliente_id_cliente, tbl_funcionario_id_funcionario, id_funcionario_executor,
                        subtotal, desconto_valor, total, id_caixa)
VALUES ('RECEBIMENTO', 2, 2, 2, 5.00, 0, 5.00, @caixa);
SET @r4 = LAST_INSERT_ID();
INSERT INTO evento_pagamento (id_evento, id_forma_pagamento, valor_recebido, valor_aplicado, troco) VALUES (@r4, @f_fiado, 5, 5, 0);
CALL adega_t_igual('Recebimento na forma FIADO: não entra no fiado eletrônico (25)', 25.00,
    (SELECT recebimentos_fiado_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));
CALL adega_t_igual('Recebimento na forma FIADO: não entra no eletrônico de vendas (30)', 30.00,
    (SELECT recebimentos_eletronicos FROM vw_caixa_resumo WHERE id_caixa = @caixa));

-- ===== Diferença continua contado - esperado =====
UPDATE caixa SET valor_contado = 145.00 WHERE id_caixa = @caixa;
CALL adega_t_igual('Diferença: contado 145 - esperado 150 = -5', -5.00,
    (SELECT diferenca_calculada FROM vw_caixa_resumo WHERE id_caixa = @caixa));

-- ===== Outro caixa não é afetado =====
INSERT INTO caixa (id_funcionario_responsavel, fundo_inicial) VALUES (1, 0);
SET @caixa2 = LAST_INSERT_ID();
CALL adega_t_igual('Isolamento: caixa sem eventos tem esperado = fundo (0) e fiado 0', 0.00,
    (SELECT valor_esperado_calculado + recebimentos_fiado_dinheiro + recebimentos_fiado_eletronicos
     FROM vw_caixa_resumo WHERE id_caixa = @caixa2));

ROLLBACK;

SELECT cenario, resultado FROM adega_t_resultado;
SELECT IF(SUM(resultado NOT LIKE 'PASS%') = 0, 'TODOS OS CENÁRIOS PASSARAM', CONCAT(SUM(resultado NOT LIKE 'PASS%'), ' CENÁRIO(S) COM FALHA')) AS resumo
FROM adega_t_resultado;

DROP PROCEDURE IF EXISTS adega_t_igual;
DROP PROCEDURE IF EXISTS adega_t_igual_ou_na;
DROP PROCEDURE IF EXISTS adega_t_checksum_view;
DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_assinatura;
