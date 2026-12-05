-- 016. Recebimento de fiado no caixa || Monólito (back-end)  [item 21 / decisões D-T = 1 e D-V = 2]
-- O pagamento de fiado é um evento tbl_evento tipo RECEBIMENTO (cliente, caixa ABERTO, funcionário, total) com
-- a forma em evento_pagamento. Antes desta migration a vw_caixa_resumo não filtrava o tipo: um RECEBIMENTO
-- entraria misturado em recebimentos_dinheiro/recebimentos_eletronicos.
-- vw_caixa_resumo:
-- - recebimentos_dinheiro, recebimentos_eletronicos e recebimentos_eletronicos_cancelados passam a contar só
--   tipo = 'VENDA' (antes: qualquer evento com caixa). Com os dados atuais (nenhum evento que não seja VENDA com
--   caixa e pagamento) os números ficam idênticos; confira com:
--     SELECT COUNT(*) FROM tbl_evento e JOIN evento_pagamento ep ON ep.id_evento = e.id_evento
--     WHERE e.id_caixa IS NOT NULL AND e.tipo <> 'VENDA';
-- - colunas novas (no fim, depois de diferenca_calculada; as demais mantêm nome e posição):
--     recebimentos_fiado_dinheiro     RECEBIMENTO não cancelado pago em forma de dinheiro (líquido de troco)
--     recebimentos_fiado_eletronicos  RECEBIMENTO não cancelado pago em forma nem dinheiro nem fiado (informativo)
-- - esperado = fundo + recebimentos_dinheiro + recebimentos_fiado_dinheiro + entradas - sangrias - devoluções.
-- RECEBIMENTO CANCELADA sai das duas colunas novas (e do esperado) sozinho: o estorno de um pagamento lançado
-- errado NÃO deve gerar DEVOLUCAO_DINHEIRO, senão o valor sai duas vezes do esperado.
-- RECEBIMENTO pago na forma FIADO não entra em nenhuma coluna (o serviço deve impedir; sem CHECK no banco).
-- O back-end atual lê recebimentos_dinheiro/recebimentos_eletronicos por nome: nada dele quebra.
-- Idempotente: pode ser executado mais de uma vez sem erro (CREATE OR REPLACE VIEW).
USE adega_underground;
SET NAMES utf8mb4;

CREATE OR REPLACE VIEW vw_caixa_resumo AS
SELECT t.id_caixa,
       t.id_funcionario_responsavel,
       t.status,
       t.aberto_em,
       t.fechado_em,
       t.fundo_inicial,
       t.recebimentos_dinheiro,
       t.recebimentos_eletronicos,
       t.entradas_adicionais,
       t.sangrias,
       t.devolucoes_dinheiro,
       t.valor_esperado_calculado,
       t.valor_contado,
       t.recebimentos_eletronicos_cancelados,
       t.estornos_eletronicos,
       t.valor_contado - t.valor_esperado_calculado AS diferenca_calculada,
       t.recebimentos_fiado_dinheiro,
       t.recebimentos_fiado_eletronicos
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
           c.fundo_inicial + COALESCE(r.dinheiro, 0) + COALESCE(r.fiado_dinheiro, 0) + COALESCE(m.entradas, 0)
               - COALESCE(m.sangrias, 0) - COALESCE(m.devolucoes, 0) AS valor_esperado_calculado,
           c.valor_contado,
           COALESCE(r.eletronico_cancelado, 0) AS recebimentos_eletronicos_cancelados,
           COALESCE(d.estornos_eletronicos, 0) AS estornos_eletronicos,
           COALESCE(r.fiado_dinheiro, 0)       AS recebimentos_fiado_dinheiro,
           COALESCE(r.fiado_eletronico, 0)     AS recebimentos_fiado_eletronicos
    FROM caixa c
    LEFT JOIN (
        SELECT e.id_caixa,
               SUM(IF(e.tipo = 'VENDA' AND f.eh_dinheiro = 1, ep.valor_aplicado, 0)) AS dinheiro,
               SUM(IF(e.tipo = 'VENDA' AND f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0,
                      ep.valor_aplicado, 0)) AS eletronico,
               SUM(IF(e.tipo = 'VENDA' AND f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0 AND e.status = 'CANCELADA',
                      ep.valor_aplicado, 0)) AS eletronico_cancelado,
               SUM(IF(e.tipo = 'RECEBIMENTO' AND e.status <> 'CANCELADA' AND f.eh_dinheiro = 1,
                      ep.valor_aplicado, 0)) AS fiado_dinheiro,
               SUM(IF(e.tipo = 'RECEBIMENTO' AND e.status <> 'CANCELADA' AND f.eh_dinheiro = 0
                          AND f.gera_saldo_devedor = 0,
                      ep.valor_aplicado, 0)) AS fiado_eletronico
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
    LEFT JOIN (
        SELECT dv.id_caixa,
               SUM(dv.valor_total) AS estornos_eletronicos
        FROM devolucao dv
        JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = dv.id_forma_reembolso
        WHERE f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0
        GROUP BY dv.id_caixa
    ) d ON d.id_caixa = c.id_caixa
) t;
