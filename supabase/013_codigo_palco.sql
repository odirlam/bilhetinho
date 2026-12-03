-- =====================================================================
-- Bilhetinho · 013 · Conectar o palco com código numérico
-- Cole no Supabase: SQL Editor > New query > Run (depois do 012).
--
-- Quem criou o evento (banda, DJ ou promoter), logado no celular, gera um
-- código de 6 números. No tablet ou celular do palco, SEM login, alguém
-- digita o código e o aparelho fica conectado àquele evento.
--   - O código vale 10 minutos e pode conectar mais de um aparelho nesse tempo.
--   - Cada aparelho pode errar no máximo 8 vezes a cada 10 minutos.
-- =====================================================================

create table if not exists public.stage_codes (
  code        text primary key check (code ~ '^[0-9]{6}$'),
  event_id    uuid not null references public.events(id) on delete cascade,
  expires_at  timestamptz not null,
  created_at  timestamptz not null default now()
);
create index if not exists stage_codes_event_idx on public.stage_codes (event_id);

create table if not exists public.stage_code_tries (
  uid  uuid not null,
  at   timestamptz not null default now()
);
create index if not exists stage_code_tries_uid_idx on public.stage_code_tries (uid, at);

alter table public.stage_codes      enable row level security;
alter table public.stage_code_tries enable row level security;
revoke all on public.stage_codes, public.stage_code_tries from anon, authenticated;

-- O dono do evento gera um código novo (o anterior deixa de valer).
create or replace function public.make_stage_code(p_event uuid)
returns table (code text, expires_at timestamptz)
language plpgsql security definer set search_path = public as $$
declare c text; tries int := 0;
begin
  if not is_real_user() then raise exception 'precisa_login'; end if;
  if not exists (select 1 from events e where e.id = p_event and e.band_id = auth.uid()) then
    raise exception 'sem_permissao';
  end if;
  delete from stage_codes s where s.event_id = p_event or s.expires_at < now();
  loop
    c := lpad((floor(random() * 1000000))::int::text, 6, '0');
    exit when not exists (select 1 from stage_codes s where s.code = c);
    tries := tries + 1;
    if tries > 20 then raise exception 'tente_de_novo'; end if;
  end loop;
  insert into stage_codes (code, event_id, expires_at) values (c, p_event, now() + interval '10 minutes');
  return query select c, now() + interval '10 minutes';
end $$;

-- O aparelho do palco (login anônimo) digita o código e fica conectado ao evento.
create or replace function public.pair_with_code(p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_event uuid;
begin
  if auth.uid() is null then raise exception 'precisa_login'; end if;
  delete from stage_code_tries t where t.at < now() - interval '10 minutes';
  if (select count(*) from stage_code_tries t where t.uid = auth.uid()) >= 8 then
    raise exception 'muitas_tentativas';
  end if;
  select s.event_id into v_event from stage_codes s
   where s.code = regexp_replace(coalesce(p_code, ''), '\D', '', 'g') and s.expires_at > now();
  if v_event is null then
    insert into stage_code_tries (uid) values (auth.uid());
    raise exception 'codigo_invalido';
  end if;
  -- Mesmo registro do pareamento por QR: o resto do app já entende.
  insert into pairings (code, tablet_uid, event_id, approved_at, expires_at)
  values ('n' || replace(gen_random_uuid()::text, '-', ''), auth.uid(), v_event, now(), now());
  return v_event;
end $$;

revoke execute on function public.make_stage_code(uuid), public.pair_with_code(text) from public, anon;
grant execute on function public.make_stage_code(uuid), public.pair_with_code(text) to authenticated;
