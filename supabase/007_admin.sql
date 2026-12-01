-- =====================================================================
-- Bilhetinho · 007 · Área administrativa (/admin)
-- Cole no Supabase: SQL Editor > New query > Run (depois do 006).
--
-- Só quem estiver na tabela "admins" consegue ver os dados da página /admin.
-- Para se tornar administrador, rode UMA vez (troque pelo SEU e-mail de login):
--
--   insert into public.admins (user_id)
--   select id from auth.users where email = 'seu-email@exemplo.com';
--
-- O e-mail precisa ser o mesmo que você usa para entrar em /banda.
-- =====================================================================

create table if not exists public.admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select is_real_user() and exists (select 1 from admins where user_id = auth.uid())
$$;
grant execute on function public.is_admin() to authenticated;

-- Resumo financeiro por evento (mesmas contas do relatório repasse_por_evento).
create or replace function public.admin_finance()
returns table (event_id uuid, dia date, banda text, evento text, pix_pagos int,
               publico_pagou numeric, repassar_banda numeric, taxa_mercado_pago numeric, fica_para_o_app numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select e.id,
         (e.starts_at at time zone 'America/Sao_Paulo')::date,
         b.name, e.name, count(*)::int,
         sum(p.amount),
         sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end),
         sum(p.amount - coalesce(p.net, round(p.amount * 0.9901, 2))),
         sum(coalesce(p.net, round(p.amount * 0.9901, 2)))
           - sum(case when r.ff then round(r.tip * 0.80, 2) else r.tip::numeric end)
    from payments p
    join requests r on r.id = p.request_id
    join events   e on e.id = r.event_id
    join bands    b on b.id = e.band_id
   where p.status = 'approved'
   group by e.id, b.name
   order by 2 desc, 3;
end $$;

-- Eventos agendados e acontecendo agora (e os que terminaram nas últimas 24 horas).
create or replace function public.admin_events()
returns table (event_id uuid, slug text, evento text, local text, banda text,
               starts_at timestamptz, ends_at timestamptz, situacao text, pix_mode text,
               pedidos int, pix_pagos int, valor_pago numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select e.id, e.slug, e.name, e.venue, b.name, e.starts_at, e.ends_at,
         case when now() between e.starts_at and e.ends_at then 'agora'
              when e.starts_at > now() then 'agendado'
              else 'terminou' end,
         e.pix_mode,
         (select count(*)::int from requests r where r.event_id = e.id),
         (select count(*)::int from requests r where r.event_id = e.id and r.tip_status = 'paid'),
         (select coalesce(sum(p.amount), 0) from payments p join requests r on r.id = p.request_id
           where r.event_id = e.id and p.status = 'approved')
    from events e join bands b on b.id = e.band_id
   where e.ends_at > now() - interval '24 hours'
   order by (now() between e.starts_at and e.ends_at) desc, e.starts_at;
end $$;

-- Bandas e DJs cadastrados, com e-mail de login.
create or replace function public.admin_bands()
returns table (band_id uuid, nome text, email text, cadastro timestamptz,
               eventos int, proximo_evento timestamptz, musicas_repertorio int)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not is_admin() then raise exception 'sem_acesso'; end if;
  return query
  select b.id, b.name, u.email::text, b.created_at,
         (select count(*)::int from public.events e where e.band_id = b.id),
         (select min(e.starts_at) from public.events e where e.band_id = b.id and e.ends_at > now()),
         (select count(*)::int from public.songs s where s.band_id = b.id)
    from public.bands b join auth.users u on u.id = b.id
   order by b.created_at desc;
end $$;

revoke execute on function public.admin_finance(), public.admin_events(), public.admin_bands() from public, anon;
grant execute on function public.admin_finance(), public.admin_events(), public.admin_bands() to authenticated;
