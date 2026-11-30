-- =====================================================================
-- Bilhetinho · 006 · Pix de verdade (Mercado Pago)
-- Cole no Supabase: SQL Editor > New query > Run (depois do 005).
--
-- Quem gera a cobrança e quem confirma o pagamento são as funções
-- "pix" e "pix-webhook" (Edge Functions). O celular da pessoa não
-- consegue mais marcar um Pix como pago sozinho.
-- =====================================================================

create table if not exists public.payments (
  id          text primary key,                 -- id do pagamento no Mercado Pago
  request_id  uuid not null references public.requests(id) on delete cascade,
  user_id     uuid not null,
  amount      numeric(10,2) not null,
  status      text not null default 'pending',  -- pending, approved, cancelled, rejected, expired...
  qr_code     text,                             -- Pix copia e cola
  qr_base64   text,                             -- imagem do QR
  expires_at  timestamptz,
  created_at  timestamptz not null default now(),
  paid_at     timestamptz,
  net         numeric(10,2)                     -- quanto caiu na conta, já sem a taxa do Mercado Pago
);
create index if not exists payments_request_idx on public.payments (request_id);

alter table public.payments enable row level security;
-- Ninguém lê nem escreve direto: só as Edge Functions (com a chave de serviço).

-- Fim do Pix simulado: o botão "Já paguei" não marca mais nada.
revoke execute on function public.simulate_payment(uuid) from public, anon, authenticated;

-- ---------- Relatórios de repasse ----------
-- Só aparecem para você no painel do Supabase (SQL Editor ou Table Editor).
-- O app (plateia, banda, tablet) não consegue ler estas visões.

-- Um resumo por evento: quanto o público pagou, quanto é da banda e quanto sobra para o app.
create or replace view public.repasse_por_evento as
select
  (e.starts_at at time zone 'America/Sao_Paulo')::date               as dia,
  b.name                                                              as banda,
  e.name                                                              as evento,
  count(*)                                                            as pix_pagos,
  sum(p.amount)                                                       as publico_pagou,
  sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end)      as repassar_banda,
  sum(p.amount - coalesce(p.net, round(p.amount * 0.9901, 2)))        as taxa_mercado_pago,
  sum(coalesce(p.net, round(p.amount * 0.9901, 2)))
    - sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end)  as fica_para_o_app
from payments p
join requests r on r.id = p.request_id
join events   e on e.id = r.event_id
join bands    b on b.id = e.band_id
where p.status = 'approved'
group by 1, 2, 3, e.id
order by 1 desc, 2;

-- Cada Pix, um por linha (para conferir com o extrato do Mercado Pago).
create or replace view public.repasse_detalhado as
select
  p.paid_at at time zone 'America/Sao_Paulo'                         as pago_em,
  b.name as banda, e.name as evento, r.song as musica, r.from_name as quem_pediu,
  case when r.ff then 'Fura-fila' else 'Pix' end                     as tipo,
  p.amount                                                            as publico_pagou,
  case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end          as repassar_banda,
  p.id                                                                as id_mercado_pago
from payments p
join requests r on r.id = p.request_id
join events   e on e.id = r.event_id
join bands    b on b.id = e.band_id
where p.status = 'approved'
order by p.paid_at desc;

revoke all on public.repasse_por_evento, public.repasse_detalhado, public.payments from anon, authenticated;

-- A banda vê, no app, quanto tem a receber de cada evento dela.
create or replace function public.my_payouts() returns table (event_id uuid, pix_pagos int, a_receber numeric)
language sql stable security definer set search_path = public as $$
  select r.event_id, count(*)::int, sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end)
    from requests r join events e on e.id = r.event_id
   where e.band_id = auth.uid() and r.tip_status = 'paid'
   group by r.event_id
$$;
grant execute on function public.my_payouts() to authenticated;
