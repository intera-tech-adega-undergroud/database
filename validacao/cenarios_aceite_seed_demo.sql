-- Cenários de aceite dos DADOS DE DEMONSTRAÇÃO (seção 10 do script_create_database.sql).
--
-- PRÉ-REQUISITO: banco recriado pelo script_create_database.sql (o seed usa datas relativas ao dia em que o
-- script rodou: histórico de D-6 a D-1 e HOJE vazio). Rode no MESMO dia em que o banco foi criado: em outro dia
-- os cenários "hoje vazio" e "últimos 6 dias" deixam de valer (o histórico "anda" com o calendário).
-- Só leitura: não altera nenhum dado (usa apenas uma tabela temporária de resultados).
--
-- Execute a partir da RAIZ do repositório database:
--   mysql --default-character-set=utf8mb4 -u root -p -e "source validacao/cenarios_aceite_seed_demo.sql"
-- Todas as linhas devem mostrar PASS; a última linha é o resumo (total, PASS, FAIL).
USE adega_underground;
SET NAMES utf8mb4;
SET SESSION group_concat_max_len = 1000000;

DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
CREATE TEMPORARY TABLE adega_t_resultado (
    ordem INT AUTO_INCREMENT PRIMARY KEY,
    cenario VARCHAR(160),
    resultado VARCHAR(400)
);

-- Vendas e recebimentos do histórico de demonstração: D-6 00:00 até hoje 00:00.
SET @ini = TIMESTAMP(DATE_SUB(CURDATE(), INTERVAL 6 DAY), '00:00:00');
SET @fim = TIMESTAMP(CURDATE(), '00:00:00');

-- ---------------------------------------------------------------------------------------------------------
-- (a) pagamentos = total e total = subtotal - desconto, em toda venda CONCLUIDA
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(a) Venda concluída: soma de evento_pagamento.valor_aplicado = total',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (vendas: ', GROUP_CONCAT(x.id_evento ORDER BY x.id_evento), ')'))
FROM (
    SELECT e.id_evento
    FROM tbl_evento e
    LEFT JOIN evento_pagamento ep ON ep.id_evento = e.id_evento
    WHERE e.tipo = 'VENDA' AND e.status = 'CONCLUIDA'
    GROUP BY e.id_evento, e.total
    HAVING NOT (COALESCE(SUM(ep.valor_aplicado), -1) <=> e.total)
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(a) Venda concluída: total = subtotal - desconto_valor',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (vendas: ', GROUP_CONCAT(id_evento ORDER BY id_evento), ')'))
FROM tbl_evento
WHERE tipo = 'VENDA' AND status = 'CONCLUIDA' AND NOT (total <=> subtotal - desconto_valor);

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(a) Pagamento: troco = recebido - aplicado e troco só em dinheiro',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (pagamentos: ', GROUP_CONCAT(ep.id_pagamento ORDER BY ep.id_pagamento), ')'))
FROM evento_pagamento ep
JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = ep.id_forma_pagamento
WHERE ep.troco <> ep.valor_recebido - ep.valor_aplicado OR (ep.troco > 0 AND f.eh_dinheiro = 0);

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(a) Desconto: valor/percentual coerentes e autorizado por admin (vendas_desconto)',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (vendas: ', GROUP_CONCAT(e.id_evento ORDER BY e.id_evento), ')'))
FROM tbl_evento e
LEFT JOIN tbl_funcionario f ON f.id_funcionario = e.id_funcionario_desconto
WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @ini AND e.desconto_valor > 0
  AND NOT (f.nome_usuario = 'admin' AND e.id_funcionario_executor = e.id_funcionario_desconto
           AND ((e.desconto_tipo = 'VALOR' AND e.desconto_percentual IS NULL)
                OR (e.desconto_tipo = 'PERCENTUAL'
                    AND e.desconto_valor = ROUND(e.subtotal * e.desconto_percentual / 100, 2))));

-- (b) subtotal = soma dos itens; item = quantidade x preço; custo congelado como o back calcula
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(b) Venda: subtotal = soma de item_evento.subtotal_item',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (vendas: ', GROUP_CONCAT(x.id_evento ORDER BY x.id_evento), ')'))
FROM (
    SELECT e.id_evento
    FROM tbl_evento e
    LEFT JOIN item_evento ie ON ie.id_evento = e.id_evento
    WHERE e.tipo = 'VENDA'
    GROUP BY e.id_evento, e.subtotal
    HAVING NOT (SUM(ie.subtotal_item) <=> e.subtotal)
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(b) Itens do histórico: sem promoção (preco_cheio NULL, desconto 0) e custo_unitario preenchido',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (itens: ', GROUP_CONCAT(CONCAT(ie.id_evento, '/', ie.id_produto)), ')'))
FROM item_evento ie
JOIN tbl_evento e ON e.id_evento = ie.id_evento
WHERE e.data_hora_evento >= @ini
  AND (ie.preco_cheio IS NOT NULL OR ie.id_promocao IS NOT NULL OR ie.desconto_promocao <> 0
       OR ie.custo_unitario IS NULL OR ie.subtotal_item <> ie.quantidade * ie.preco_unitario);

-- Custo esperado por produto (regra do CustoItemVenda, arredondada no fim): unidade/diversos = custo do produto;
-- dose = custo da garrafa x volume da dose / volume da garrafa; drink e combo = soma da composição.
DROP TEMPORARY TABLE IF EXISTS adega_t_custo;
CREATE TEMPORARY TABLE adega_t_custo (id_produto INT PRIMARY KEY, custo_bruto DECIMAL(20,10));
INSERT INTO adega_t_custo
SELECT p.id_produto,
       CASE
           WHEN c.categoria IN ('BEBIDA UNIDADE', 'DIVERSOS') THEN p.custo_unitario
           WHEN c.categoria = 'BEBIDA FRACIONADA' THEN pai.custo_unitario * p.volume_ml / pai.volume_ml
       END
FROM tbl_produto p
JOIN dmsao_categoria c ON c.id_categoria = p.id_categoria
LEFT JOIN tbl_produto pai ON pai.id_produto = p.id_produto_pai
WHERE c.categoria IN ('BEBIDA UNIDADE', 'DIVERSOS', 'BEBIDA FRACIONADA');
DROP TEMPORARY TABLE IF EXISTS adega_t_custo2;
CREATE TEMPORARY TABLE adega_t_custo2 LIKE adega_t_custo;
INSERT INTO adega_t_custo2 SELECT * FROM adega_t_custo;
INSERT INTO adega_t_custo
SELECT cb.tbl_produto_id_combo,
       SUM(CASE WHEN cb.quantidade_ml IS NOT NULL THEN g.custo_unitario * cb.quantidade_ml / g.volume_ml
                ELSE k.custo_bruto * cb.quantidade_produto END)
FROM tbl_combo cb
JOIN tbl_produto g ON g.id_produto = cb.tbl_produto_id_produto
JOIN adega_t_custo2 k ON k.id_produto = cb.tbl_produto_id_produto
GROUP BY cb.tbl_produto_id_combo;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(b) Custo congelado no item = regra do back (unidade, dose, drink, combo)',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (itens: ', GROUP_CONCAT(CONCAT(ie.id_evento, '/', ie.id_produto, '=',
                                                                      ie.custo_unitario)), ')'))
FROM item_evento ie
JOIN tbl_evento e ON e.id_evento = ie.id_evento
LEFT JOIN adega_t_custo k ON k.id_produto = ie.id_produto
WHERE e.data_hora_evento >= @ini AND NOT (ie.custo_unitario <=> ROUND(k.custo_bruto, 2));

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(b) Composição gravada (evento_combo_item) = tbl_combo x quantidade, para todo combo e drink',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (', GROUP_CONCAT(DISTINCT x.chave), ')'))
FROM (
    -- linha esperada sem gravação ou com quantidade diferente
    SELECT CONCAT(ie.id_evento, '/', cb.tbl_produto_id_produto) AS chave
    FROM item_evento ie
    JOIN tbl_evento e ON e.id_evento = ie.id_evento
    JOIN tbl_combo cb ON cb.tbl_produto_id_combo = ie.id_produto
    LEFT JOIN evento_combo_item eci ON eci.id_evento = ie.id_evento AND eci.id_combo = ie.id_produto
                                   AND eci.id_componente = cb.tbl_produto_id_produto
    WHERE e.data_hora_evento >= @ini
      AND NOT (eci.quantidade_por_combo <=> cb.quantidade_produto
               AND eci.quantidade_total <=> cb.quantidade_produto * ie.quantidade
               AND eci.quantidade_ml <=> cb.quantidade_ml)
    UNION ALL
    -- linha gravada que não existe no cadastro
    SELECT CONCAT(eci.id_evento, '/', eci.id_componente)
    FROM evento_combo_item eci
    LEFT JOIN tbl_combo cb ON cb.tbl_produto_id_combo = eci.id_combo AND cb.tbl_produto_id_produto = eci.id_componente
    WHERE cb.tbl_produto_id_combo IS NULL
) x;

-- (c) livros encadeados e saldo final = último saldo do livro
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) movimento_estoque encadeado: saldo_anterior = saldo_posterior do movimento anterior do produto',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (movimentos: ', GROUP_CONCAT(id_movimento_estoque), ')'))
FROM (
    SELECT id_movimento_estoque, saldo_anterior,
           LAG(saldo_posterior) OVER (PARTITION BY id_produto ORDER BY id_movimento_estoque) AS anterior
    FROM movimento_estoque
) x
WHERE x.anterior IS NOT NULL AND x.anterior <> x.saldo_anterior;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) movimento_estoque em ordem cronológica (id crescente = criado_em não decrescente)',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (movimentos: ', GROUP_CONCAT(id_movimento_estoque), ')'))
FROM (
    SELECT id_movimento_estoque, criado_em,
           LAG(criado_em) OVER (ORDER BY id_movimento_estoque) AS anterior
    FROM movimento_estoque
) x
WHERE x.anterior > x.criado_em;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) tbl_produto.qtd_unidade = último saldo_posterior do livro de cada produto',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (', GROUP_CONCAT(CONCAT(p.nome, ': ', p.qtd_unidade, ' x ', m.saldo_posterior)), ')'))
FROM tbl_produto p
JOIN movimento_estoque m ON m.id_produto = p.id_produto
WHERE m.id_movimento_estoque = (SELECT MAX(m2.id_movimento_estoque) FROM movimento_estoque m2 WHERE m2.id_produto = p.id_produto)
  AND p.qtd_unidade <> m.saldo_posterior;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) movimento_volume encadeado: ml_anterior = ml_posterior do movimento anterior da garrafa',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (movimentos: ', GROUP_CONCAT(id_movimento_volume), ')'))
FROM (
    SELECT id_movimento_volume, ml_anterior,
           LAG(ml_posterior) OVER (PARTITION BY id_unidade_bebida ORDER BY id_movimento_volume) AS anterior
    FROM movimento_volume
) x
WHERE x.anterior IS NOT NULL AND x.anterior <> x.ml_anterior;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) tbl_unidade_bebida.ml_atual = último ml_posterior do livro de volume da garrafa',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (garrafas: ', GROUP_CONCAT(CONCAT(u.id_unidade_bebida, ': ', u.ml_atual, ' x ', m.ml_posterior)), ')'))
FROM tbl_unidade_bebida u
JOIN movimento_volume m ON m.id_unidade_bebida = u.id_unidade_bebida
WHERE m.id_movimento_volume = (SELECT MAX(m2.id_movimento_volume) FROM movimento_volume m2
                               WHERE m2.id_unidade_bebida = u.id_unidade_bebida)
  AND u.ml_atual <> m.ml_posterior;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) Toda venda do histórico baixou estoque (movimento_estoque ou movimento_volume com o evento)',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (vendas: ', GROUP_CONCAT(e.id_evento), ')'))
FROM tbl_evento e
WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @ini
  AND NOT EXISTS (SELECT 1 FROM movimento_estoque m WHERE m.id_evento = e.id_evento AND m.tipo = 'VENDA')
  AND NOT EXISTS (SELECT 1 FROM movimento_volume v WHERE v.id_evento = e.id_evento AND v.tipo = 'VENDA');

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(c) Garrafas para a demo: Vodka aberta > 250 ml, Whisky lacrada com 1000 ml',
       IF(SUM(p.nome = 'Vodka Smirnoff 998ml' AND u.status = 'ABERTO' AND u.ml_atual > 250) = 1
          AND SUM(p.nome = 'Whisky Red Label 1L' AND u.status = 'FECHADO' AND u.ml_atual = 1000) = 1,
          'PASS', 'FAIL')
FROM tbl_unidade_bebida u
JOIN tbl_produto p ON p.id_produto = u.id_produto;

-- (d) saldo devedor = extrato (vendas fiado ativas - recebimentos ativos - devoluções reembolsadas em fiado)
DROP TEMPORARY TABLE IF EXISTS adega_t_extrato;
CREATE TEMPORARY TABLE adega_t_extrato (id_cliente INT PRIMARY KEY, extrato DECIMAL(12,2));
INSERT INTO adega_t_extrato
SELECT c.id_cliente,
       COALESCE((SELECT SUM(CASE
                    WHEN e.tipo = 'RECEBIMENTO' THEN -COALESCE(e.total, 0)
                    WHEN EXISTS (SELECT 1 FROM evento_pagamento p WHERE p.id_evento = e.id_evento)
                        THEN (SELECT COALESCE(SUM(p.valor_aplicado), 0) FROM evento_pagamento p
                              JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = p.id_forma_pagamento
                              WHERE p.id_evento = e.id_evento AND f.gera_saldo_devedor = 1)
                    WHEN e.pago = 0 THEN COALESCE(e.total, 0)
                    ELSE 0 END)
                 FROM tbl_evento e
                 WHERE e.tbl_cliente_id_cliente = c.id_cliente AND e.tipo IN ('VENDA', 'RECEBIMENTO')
                   AND e.status = 'CONCLUIDA'), 0)
       - COALESCE((SELECT SUM(d.valor_total) FROM devolucao d
                   JOIN tbl_evento e ON e.id_evento = d.id_evento
                   JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = d.id_forma_reembolso
                   WHERE e.tbl_cliente_id_cliente = c.id_cliente AND f.gera_saldo_devedor = 1), 0)
FROM tbl_cliente c;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(d) saldo_devedor = extrato de fiado, para todos os clientes',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (', GROUP_CONCAT(CONCAT(c.nome, ': ', c.saldo_devedor, ' x ', x.extrato)), ')'))
FROM tbl_cliente c
JOIN adega_t_extrato x ON x.id_cliente = c.id_cliente
WHERE NOT (c.saldo_devedor <=> x.extrato);

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(d) Dívidas em aberto: Carlos 165,00, Mariana 42,00, Rafael e Juninho 0,00',
       IF(SUM(nome LIKE 'Carlos Silva%' AND saldo_devedor = 165.00) = 1
          AND SUM(nome = 'Mariana Oliveira' AND saldo_devedor = 42.00) = 1
          AND SUM(nome IN ('Rafael Mendes', 'Juninho') AND compra_fiado = 1 AND saldo_devedor = 0) = 2,
          'PASS', CONCAT('FAIL (', GROUP_CONCAT(CONCAT(nome, '=', saldo_devedor)), ')'))
FROM tbl_cliente;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(d) Recebimento de fiado: com caixa, 1 pagamento = total, forma não FIADO; há 1 parcial',
       IF(SUM(ok) = COUNT(*) AND COUNT(*) >= 1 AND SUM(parcial) >= 1, 'PASS',
          CONCAT('FAIL (recebimentos=', COUNT(*), ', ok=', SUM(ok), ', parciais=', SUM(parcial), ')'))
FROM (
    SELECT e.id_evento,
           (e.id_caixa IS NOT NULL AND e.status = 'CONCLUIDA' AND e.total = e.subtotal
            AND (SELECT COUNT(*) FROM evento_pagamento p WHERE p.id_evento = e.id_evento) = 1
            AND (SELECT SUM(p.valor_aplicado) FROM evento_pagamento p WHERE p.id_evento = e.id_evento) = e.total
            AND NOT EXISTS (SELECT 1 FROM evento_pagamento p JOIN dmsao_forma_pagamento f
                              ON f.id_forma_pagamento = p.id_forma_pagamento
                            WHERE p.id_evento = e.id_evento AND f.gera_saldo_devedor = 1)) AS ok,
           (x.extrato > 0) AS parcial
    FROM tbl_evento e
    JOIN adega_t_extrato x ON x.id_cliente = e.tbl_cliente_id_cliente
    WHERE e.tipo = 'RECEBIMENTO' AND e.data_hora_evento >= @ini
) r;

-- (e) caixas fechados: esperado da view e diferença planejada
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(e) Caixa fechado: valor_esperado = vw_caixa_resumo e diferenca = contado - esperado',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (caixas: ', GROUP_CONCAT(c.id_caixa), ')'))
FROM caixa c
JOIN vw_caixa_resumo v ON v.id_caixa = c.id_caixa
WHERE c.status = 'FECHADO'
  AND NOT (c.valor_esperado <=> v.valor_esperado_calculado
           AND c.diferenca <=> c.valor_contado - c.valor_esperado
           AND c.diferenca <=> v.diferenca_calculada);

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(e) Diferenças: 4 caixas com 0,00, 1 com -2,00 e 1 com +1,00 (com observação)',
       IF(COUNT(*) = 6 AND SUM(diferenca = 0) = 4
          AND SUM(diferenca = -2.00 AND observacao IS NOT NULL) = 1
          AND SUM(diferenca = 1.00 AND observacao IS NOT NULL) = 1, 'PASS',
          CONCAT('FAIL (', GROUP_CONCAT(CONCAT(id_caixa, ':', diferenca)), ')'))
FROM caixa
WHERE aberto_em >= @ini;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(e) Caixas: 1 por dia (D-6 a D-1), caixa_lucas abre e fecha, fundo 100 (um dia 150)',
       IF(COUNT(*) = 6 AND COUNT(DISTINCT DATE(c.aberto_em)) = 6
          AND SUM(f.nome_usuario = 'caixa_lucas' AND c.id_funcionario_fechamento = c.id_funcionario_responsavel) = 6
          AND SUM(c.fundo_inicial = 100.00) = 5 AND SUM(c.fundo_inicial = 150.00) = 1
          AND SUM(c.fechado_em > c.aberto_em AND DATE(c.fechado_em) = DATE(c.aberto_em)) = 6, 'PASS', 'FAIL')
FROM caixa c
JOIN tbl_funcionario f ON f.id_funcionario = c.id_funcionario_responsavel
WHERE c.aberto_em >= @ini;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(e) Gaveta: 2 sangrias e 2 suprimentos (entrada adicional) com motivo; 1 devolução em dinheiro',
       IF(SUM(tipo = 'SANGRIA') = 2 AND SUM(tipo = 'ENTRADA_ADICIONAL') = 2
          AND SUM(tipo = 'DEVOLUCAO_DINHEIRO' AND id_devolucao IS NOT NULL) = 1
          AND SUM(CHAR_LENGTH(TRIM(motivo)) = 0) = 0, 'PASS', 'FAIL')
FROM movimento_caixa
WHERE criado_em >= @ini;

-- (f) tudo com caixa, nada aberto, hoje vazio
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Nenhuma venda/recebimento do histórico sem id_caixa',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (eventos: ', GROUP_CONCAT(id_evento), ')'))
FROM tbl_evento
WHERE tipo IN ('VENDA', 'RECEBIMENTO') AND data_hora_evento >= @ini AND id_caixa IS NULL;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Evento sempre dentro do horário do seu caixa (abertura <= evento <= fechamento)',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (eventos: ', GROUP_CONCAT(e.id_evento), ')'))
FROM tbl_evento e
JOIN caixa c ON c.id_caixa = e.id_caixa
WHERE e.data_hora_evento < c.aberto_em OR e.data_hora_evento > c.fechado_em;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Informativo: eventos antigos da seção 5 (anteriores ao caixa) seguem sem id_caixa',
       CONCAT('PASS (', COUNT(*), ' eventos antigos, fora do histórico de demonstração)')
FROM tbl_evento
WHERE data_hora_evento < @ini AND id_caixa IS NULL;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Nenhum caixa aberto',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (caixas abertos: ', GROUP_CONCAT(id_caixa), ')'))
FROM caixa
WHERE status = 'ABERTO';

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Hoje vazio: nenhum evento, caixa, pagamento ou movimento a partir de hoje 00:00',
       IF(x.n = 0, 'PASS', CONCAT('FAIL (', x.n, ' linhas de hoje)'))
FROM (
    SELECT (SELECT COUNT(*) FROM tbl_evento WHERE data_hora_evento >= @fim)
         + (SELECT COUNT(*) FROM caixa WHERE aberto_em >= @fim)
         + (SELECT COUNT(*) FROM evento_pagamento WHERE id_evento > 8 AND criado_em >= @fim)
         + (SELECT COUNT(*) FROM movimento_caixa WHERE criado_em >= @fim)
         + (SELECT COUNT(*) FROM movimento_estoque WHERE criado_em >= @fim)
         + (SELECT COUNT(*) FROM movimento_volume WHERE criado_em >= @fim)
         + (SELECT COUNT(*) FROM devolucao WHERE criado_em >= @fim) AS n
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(f) Horário do histórico entre 17:30 e 23:50',
       IF(COUNT(*) = 0, 'PASS', CONCAT('FAIL (', COUNT(*), ' linhas fora do horário)'))
FROM (
    SELECT data_hora_evento AS t FROM tbl_evento WHERE data_hora_evento >= @ini
    UNION ALL SELECT criado_em FROM movimento_estoque WHERE criado_em >= @ini
    UNION ALL SELECT criado_em FROM movimento_volume WHERE criado_em >= @ini
    UNION ALL SELECT criado_em FROM movimento_caixa WHERE criado_em >= @ini
    UNION ALL SELECT aberto_em FROM caixa WHERE aberto_em >= @ini
    UNION ALL SELECT fechado_em FROM caixa WHERE aberto_em >= @ini
) x
WHERE TIME(x.t) < '17:30:00' OR TIME(x.t) > '23:50:00';

-- (g) custo_total só em PERDA/AMOSTRA e nunca nulo nelas
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(g) custo_total só em PERDA/AMOSTRA e preenchido nelas (estoque e volume)',
       IF(x.n = 0, 'PASS', CONCAT('FAIL (', x.n, ' movimentos)'))
FROM (
    SELECT (SELECT COUNT(*) FROM movimento_estoque
            WHERE (tipo IN ('PERDA', 'AMOSTRA')) <> (custo_total IS NOT NULL))
         + (SELECT COUNT(*) FROM movimento_volume
            WHERE (tipo IN ('PERDA', 'AMOSTRA')) <> (custo_total IS NOT NULL)) AS n
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(g) Perdas e amostra: 3 perdas (garrafa de Vodka, drink, dose de Whisky) e 1 amostra, com autor e motivo',
       IF(SUM(tipo = 'PERDA' AND item = 'vodka') = 1 AND SUM(tipo = 'PERDA' AND item = 'drink') >= 1
          AND SUM(tipo = 'PERDA' AND item = 'dose') = 1 AND SUM(tipo = 'AMOSTRA') = 1
          AND SUM(id_funcionario IS NULL OR CHAR_LENGTH(TRIM(COALESCE(motivo, ''))) = 0) = 0, 'PASS', 'FAIL')
FROM (
    SELECT m.tipo, IF(p.nome = 'Vodka Smirnoff 998ml', 'vodka', 'drink') AS item, m.id_funcionario, m.motivo
    FROM movimento_estoque m JOIN tbl_produto p ON p.id_produto = m.id_produto
    WHERE m.tipo IN ('PERDA', 'AMOSTRA')
    UNION ALL
    SELECT v.tipo, IF(v.id_produto_vendido IS NULL, 'dose', 'drink'), v.id_funcionario, v.motivo
    FROM movimento_volume v
    WHERE v.tipo IN ('PERDA', 'AMOSTRA')
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(g) custo_total = custo do produto x quantidade (estoque) e custo da garrafa x ml / volume (volume)',
       IF(x.n = 0, 'PASS', CONCAT('FAIL (', x.n, ' movimentos)'))
FROM (
    SELECT (SELECT COUNT(*) FROM movimento_estoque m JOIN tbl_produto p ON p.id_produto = m.id_produto
            WHERE m.tipo IN ('PERDA', 'AMOSTRA') AND m.custo_total <> ROUND(p.custo_unitario * -m.quantidade_delta, 2))
         + (SELECT COUNT(*) FROM movimento_volume v
            JOIN tbl_unidade_bebida u ON u.id_unidade_bebida = v.id_unidade_bebida
            JOIN tbl_produto g ON g.id_produto = u.id_produto
            WHERE v.tipo IN ('PERDA', 'AMOSTRA') AND v.custo_total <> ROUND(g.custo_unitario * -v.ml_delta / g.volume_ml, 2)) AS n
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(g) 2 entradas de estoque (Heineken +60, Amstel +48) com motivo',
       IF(COUNT(*) = 2 AND SUM(p.nome LIKE '%Heineken%' AND m.quantidade_delta = 60) = 1
          AND SUM(p.nome LIKE '%Amstel%' AND m.quantidade_delta = 48) = 1 AND SUM(m.motivo IS NULL) = 0, 'PASS', 'FAIL')
FROM movimento_estoque m
JOIN tbl_produto p ON p.id_produto = m.id_produto
WHERE m.tipo = 'ENTRADA';

-- (h) reposição: saldo <= mínimo nas categorias do alerta (BEBIDA UNIDADE e DIVERSOS)
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(h) Reposição = Gelo de Coco, Pringles, Monster e Whisky (no limite: 5 = mínimo)',
       IF(GROUP_CONCAT(CONCAT(p.nome, ':', p.qtd_unidade) ORDER BY p.nome SEPARATOR ', ')
              = 'Batata Pringles Original:0, Energético Monster 473ml:17, Gelo de Coco Copão:12, Whisky Red Label 1L:5',
          'PASS', CONCAT('FAIL (', GROUP_CONCAT(CONCAT(p.nome, ':', p.qtd_unidade) ORDER BY p.nome SEPARATOR ', '), ')'))
FROM tbl_produto p
JOIN dmsao_categoria c ON c.id_categoria = p.id_categoria
WHERE c.categoria IN ('BEBIDA UNIDADE', 'DIVERSOS') AND p.qtd_unidade <= p.qtd_minimo;

-- (i) contagens e cenários especiais
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Vendas do histórico: 45 (6 a 10 por dia), 1 cancelada',
       IF(COUNT(*) = 45 AND SUM(status = 'CANCELADA') = 1
          AND MIN(por_dia) >= 6 AND MAX(por_dia) <= 10, 'PASS',
          CONCAT('FAIL (vendas=', COUNT(*), ', canceladas=', SUM(status = 'CANCELADA'), ')'))
FROM (
    SELECT e.status, COUNT(*) OVER (PARTITION BY DATE(e.data_hora_evento)) AS por_dia
    FROM tbl_evento e
    WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @ini
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Venda cancelada: estoque e ml devolvidos no livro (CANCELAMENTO), sem devolução em dinheiro (Pix)',
       IF(COUNT(*) = 1
          AND SUM((SELECT COUNT(*) FROM movimento_estoque m WHERE m.id_evento = e.id_evento AND m.tipo = 'CANCELAMENTO')) >= 1
          AND SUM((SELECT COUNT(*) FROM movimento_volume v WHERE v.id_evento = e.id_evento AND v.tipo = 'CANCELAMENTO')) >= 1
          AND SUM((SELECT COALESCE(SUM(m.quantidade_delta), 0) FROM movimento_estoque m WHERE m.id_evento = e.id_evento)) = 0
          AND SUM((SELECT COALESCE(SUM(v.ml_delta), 0) FROM movimento_volume v WHERE v.id_evento = e.id_evento)) = 0
          AND SUM((SELECT COUNT(*) FROM movimento_caixa mc WHERE mc.id_evento = e.id_evento)) = 0, 'PASS', 'FAIL')
FROM tbl_evento e
WHERE e.tipo = 'VENDA' AND e.status = 'CANCELADA' AND e.data_hora_evento >= @ini;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Devolução parcial: 1, soma dos itens = valor_total, DEVOLUCAO no estoque só do que retorna',
       IF(COUNT(*) = 1
          AND SUM(d.valor_total = (SELECT SUM(di.valor) FROM devolucao_item di WHERE di.id_devolucao = d.id_devolucao))
              = 1
          AND SUM((SELECT COALESCE(SUM(di.quantidade), 0) FROM devolucao_item di
                   WHERE di.id_devolucao = d.id_devolucao AND di.retorna_estoque = 1)
                  = (SELECT COALESCE(SUM(m.quantidade_delta), 0) FROM movimento_estoque m
                     WHERE m.id_evento = d.id_evento AND m.tipo = 'DEVOLUCAO')) = 1
          AND SUM((SELECT COUNT(*) FROM devolucao_item di WHERE di.id_devolucao = d.id_devolucao
                   AND di.retorna_estoque = 0)) >= 1
          AND SUM(e.status = 'CONCLUIDA') = 1, 'PASS', 'FAIL')
FROM devolucao d
JOIN tbl_evento e ON e.id_evento = d.id_evento;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Pagamento dividido: 3 vendas com 2 linhas em evento_pagamento (troco na parte em dinheiro)',
       IF(COUNT(*) = 3 AND SUM(tem_dinheiro_com_troco) = 2, 'PASS',
          CONCAT('FAIL (', COUNT(*), ' vendas divididas)'))
FROM (
    SELECT ep.id_evento,
           MAX(f.eh_dinheiro = 1 AND ep.troco > 0) AS tem_dinheiro_com_troco
    FROM evento_pagamento ep
    JOIN tbl_evento e ON e.id_evento = ep.id_evento
    JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = ep.id_forma_pagamento
    WHERE e.data_hora_evento >= @ini
    GROUP BY ep.id_evento
    HAVING COUNT(*) = 2
) x;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Descontos: 3 vendas (pelo menos 1 VALOR e 1 PERCENTUAL)',
       IF(COUNT(*) = 3 AND SUM(desconto_tipo = 'VALOR') >= 1 AND SUM(desconto_tipo = 'PERCENTUAL') >= 1, 'PASS',
          CONCAT('FAIL (', COUNT(*), ' vendas com desconto)'))
FROM tbl_evento
WHERE tipo = 'VENDA' AND data_hora_evento >= @ini AND desconto_valor > 0;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Formas variadas: Dinheiro, Pix, Débito, Crédito e Fiado usadas no histórico',
       IF(COUNT(DISTINCT f.codigo) = 5, 'PASS', CONCAT('FAIL (', GROUP_CONCAT(DISTINCT f.codigo), ')'))
FROM evento_pagamento ep
JOIN tbl_evento e ON e.id_evento = ep.id_evento
JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = ep.id_forma_pagamento
WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @ini;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Itens de todos os 12 produtos e vendedores variados (caixa_lucas a maioria)',
       IF((SELECT COUNT(DISTINCT ie.id_produto) FROM item_evento ie JOIN tbl_evento e ON e.id_evento = ie.id_evento
           WHERE e.data_hora_evento >= @ini) = 12
          AND COUNT(DISTINCT e.tbl_funcionario_id_funcionario) = 3
          AND SUM(f.nome_usuario = 'caixa_lucas') > COUNT(*) / 2, 'PASS', 'FAIL')
FROM tbl_evento e
JOIN tbl_funcionario f ON f.id_funcionario = e.tbl_funcionario_id_funcionario
WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @ini;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Mais vendidos (líquido de devoluções): Heineken 1º e Amstel 2º, sem empate',
       IF(SUBSTRING_INDEX(GROUP_CONCAT(nome ORDER BY qtd DESC SEPARATOR '|'), '|', 2)
              = 'Cerveja Heineken Long Neck|Cerveja Amstel Latão'
          AND COUNT(*) = COUNT(DISTINCT qtd), 'PASS',
          CONCAT('FAIL (', GROUP_CONCAT(CONCAT(nome, '=', qtd) ORDER BY qtd DESC SEPARATOR ', '), ')'))
FROM (
    SELECT p.nome,
           SUM(ie.quantidade)
           - COALESCE((SELECT SUM(di.quantidade) FROM devolucao_item di JOIN devolucao d ON d.id_devolucao = di.id_devolucao
                       JOIN tbl_evento e2 ON e2.id_evento = d.id_evento
                       WHERE di.id_produto = p.id_produto AND e2.data_hora_evento >= @ini), 0) AS qtd
    FROM item_evento ie
    JOIN tbl_evento e ON e.id_evento = ie.id_evento
    JOIN tbl_produto p ON p.id_produto = ie.id_produto
    WHERE e.tipo = 'VENDA' AND e.status = 'CONCLUIDA' AND e.data_hora_evento >= @ini
    GROUP BY p.id_produto, p.nome
) x;

SET @prom_ini = (SELECT MIN(inicio_vigencia) FROM promocao WHERE nome = 'Heineken 10% off');
INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Promoção ''Heineken 10% off'' vigente agora e nenhuma venda histórica na vigência',
       IF(COUNT(*) = 1
          AND (SELECT COUNT(*) FROM tbl_evento e WHERE e.tipo = 'VENDA' AND e.data_hora_evento >= @prom_ini) = 0,
          'PASS', 'FAIL')
FROM promocao pr
JOIN tbl_produto p ON p.id_produto = pr.id_produto
JOIN tbl_funcionario f ON f.id_funcionario = pr.id_funcionario_criador
WHERE pr.nome = 'Heineken 10% off' AND pr.ativo = 1 AND pr.alvo = 'PRODUTO' AND p.nome LIKE '%Heineken%'
  AND pr.tipo_beneficio = 'PERCENTUAL' AND pr.valor = 10.00 AND f.nome_usuario = 'admin'
  AND pr.inicio_vigencia <= NOW() AND NOW() < pr.fim_vigencia
  AND DATE(pr.inicio_vigencia) = DATE_SUB(CURDATE(), INTERVAL 1 DAY)
  AND DATE(pr.fim_vigencia) = DATE_ADD(CURDATE(), INTERVAL 8 DAY);

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Perfis: barman_igor com 6 permissões de barman, admin com todas, caixa_lucas com 5',
       IF(SUM(f.nome_usuario = 'barman_igor') = 6
          AND SUM(f.nome_usuario = 'barman_igor' AND p.permissao IN ('produtos_ver', 'estoque_ver', 'estoque_entrada',
                  'estoque_perdas', 'estoque_historico', 'vendas_registrar')) = 6
          AND SUM(f.nome_usuario = 'admin') = (SELECT COUNT(*) FROM dmsao_permissao)
          AND SUM(f.nome_usuario = 'caixa_lucas') = 5, 'PASS', 'FAIL')
FROM permissao_funcionario pf
JOIN tbl_funcionario f ON f.id_funcionario = pf.tbl_funcionario_id_funcionario
JOIN dmsao_permissao p ON p.id_permissao = pf.dmsao_permissao_id_permissao;

INSERT INTO adega_t_resultado (cenario, resultado)
SELECT '(i) Estoque alvo: Whisky 5, Gelo 12, Pringles 0, Monster 17; demais acima do mínimo',
       IF(SUM(nome = 'Whisky Red Label 1L' AND qtd_unidade = 5) = 1
          AND SUM(nome = 'Gelo de Coco Copão' AND qtd_unidade = 12) = 1
          AND SUM(nome = 'Batata Pringles Original' AND qtd_unidade = 0) = 1
          AND SUM(nome = 'Energético Monster 473ml' AND qtd_unidade = 17) = 1
          AND SUM(nome IN ('Cerveja Heineken Long Neck', 'Cerveja Amstel Latão', 'Refrigerante Coca-Cola Lata',
                           'Vodka Smirnoff 998ml') AND qtd_unidade > qtd_minimo) = 4, 'PASS', 'FAIL')
FROM tbl_produto;

-- ---------------------------------------------------------------------------------------------------------
SELECT ordem, cenario, resultado FROM adega_t_resultado ORDER BY ordem;

SELECT CONCAT('RESUMO: ', COUNT(*), ' cenários, ', SUM(resultado LIKE 'PASS%'), ' PASS, ',
              SUM(resultado NOT LIKE 'PASS%'), ' FAIL') AS resumo
FROM adega_t_resultado;

DROP TEMPORARY TABLE IF EXISTS adega_t_resultado;
DROP TEMPORARY TABLE IF EXISTS adega_t_custo;
DROP TEMPORARY TABLE IF EXISTS adega_t_custo2;
DROP TEMPORARY TABLE IF EXISTS adega_t_extrato;
