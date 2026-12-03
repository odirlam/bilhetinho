-- =====================================================================
-- Bilhetinho · 014 · Estatísticas no /admin
-- Cole no Supabase: SQL Editor > New query > Run (depois do 013).
--
-- Passa a registrar quem abre a página do evento (só entrou), para medir
-- quantas pessoas entraram x quantas pediram música, entraram no coração etc.
-- Esse número só conta a partir de quando este SQL for aplicado.
-- =====================================================================

create table if not exists public.event_visits (
  event_id  uuid not null references public.events(id) on delete cascade,
  user_id   uuid not null,
  first_at  timestamptz not null default now(),
  last_at   timestamptz not null default now(),
  primary key (event_id, user_id)
);
alter table public.event_visits enable row level security;
revoke all on public.event_visits from anon, authenticated;

-- A página da plateia chama ao abrir o evento.
create or replace function public.mark_visit(p_event uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  insert into event_visits (event_id, user_id) values (p_event, auth.uid())
  on conflict (event_id, user_id) do update set last_at = now();
exception when foreign_key_violation then return;  -- evento inexistente: ignora
end $$;
grant execute on function public.mark_visit(uuid) to authenticated;

-- Números para o /admin. p_days = 7, 30... ou null para "desde o começo".
-- O período é pelo dia do evento (início).
create or replace function public.admin_stats(p_days int default null) returns json
language plpgsql stable security definer set search_path = public as $$
declare r json;
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  with ev as (
    select e.* from events e
     where p_days is null or e.starts_at >= now() - make_interval(days => p_days)
  ),
  rq as (select r.* from requests r join ev on ev.id = r.event_id),
  pay as (select p.* from payments p join rq on rq.id = p.request_id),
  hp as (select h.* from heart_profiles h join ev on ev.id = h.event_id),
  hm as (select m.* from heart_matches m join ev on ev.id = m.event_id)
  select json_build_object(
    'publico', json_build_object(
      'entraram',          (select count(distinct v.user_id) from event_visits v join ev on ev.id = v.event_id),
      'pediram',           (select count(distinct user_id) from rq),
      'votaram',           (select count(distinct vo.user_id) from votes vo join rq on rq.id = vo.request_id),
      'pagaram_pix',       (select count(distinct rq.user_id) from rq where tip_status = 'paid')
    ),
    'pedidos', json_build_object(
      'total',             (select count(*) from rq),
      'tocadas',           (select count(*) from rq where status = 'tocada'),
      'nao_tenho',         (select count(*) from rq where status = 'nao'),
      'ficaram_na_fila',   (select count(*) from rq r join ev on ev.id = r.event_id where r.status in ('fila', 'tocando') and ev.ends_at < now()),
      'votos',             (select count(*) from votes vo join rq on rq.id = vo.request_id),
      'com_dedicatoria',   (select count(*) from rq where coalesce(message, '') <> '')
    ),
    'pix', json_build_object(
      'pagos',             (select count(*) from pay where status = 'approved'),
      'valor_pago',        (select coalesce(sum(amount), 0) from pay where status = 'approved'),
      'fura_filas',        (select count(*) from pay p join rq on rq.id = p.request_id where p.status = 'approved' and rq.ff),
      'devolvidos',        (select count(*) from pay where status = 'refunded'),
      'qr_sem_pagar',      (select count(*) from pay where status not in ('approved', 'refunded'))
    ),
    'coracao', json_build_object(
      'entraram',          (select count(*) from hp),
      'com_foto',          (select count(*) from hp where has_photo),
      'curtidas',          (select count(*) from heart_likes l join ev on ev.id = l.event_id where l.liked),
      'passes',            (select count(*) from heart_likes l join ev on ev.id = l.event_id where not l.liked),
      'matches',           (select count(*) from hm),
      'mensagens',         (select count(*) from heart_messages ms join hm on hm.id = ms.match_id),
      'convites_drink',    (select count(*) from heart_messages ms join hm on hm.id = ms.match_id where ms.kind = 'drink'),
      'denuncias',         (select count(*) from heart_blocks b join ev on ev.id = b.event_id where b.is_report),
      'removidos',         (select count(*) from hp where hidden)
    ),
    'bandas', json_build_object(
      'cadastradas',       (select count(*) from bands),
      'com_evento',        (select count(distinct band_id) from ev),
      'eventos',           (select count(*) from ev)
    ),
    'top_musicas', coalesce((
      select json_agg(t) from (
        select min(song) as musica, count(*) as pedidos, sum(votes) as votos
          from rq group by norm(song) order by count(*) desc, sum(votes) desc limit 10
      ) t), '[]'::json),
    'por_evento', coalesce((
      select json_agg(t order by t.inicio desc) from (
        select ev.id, ev.name as evento, b.name as banda, ev.starts_at as inicio,
               (select count(distinct v.user_id) from event_visits v where v.event_id = ev.id) as entraram,
               (select count(*) from rq where rq.event_id = ev.id) as pedidos,
               (select count(*) from pay p join rq on rq.id = p.request_id where rq.event_id = ev.id and p.status = 'approved') as pix_pagos,
               (select count(*) from hp where hp.event_id = ev.id) as coracao,
               (select count(*) from hm where hm.event_id = ev.id) as matches
          from ev join bands b on b.id = ev.band_id
      ) t), '[]'::json)
  ) into r;
  return r;
end $$;
revoke execute on function public.admin_stats(int) from public, anon;
grant execute on function public.admin_stats(int) to authenticated;
