-- =====================================================================
-- Bilhetinho · 005 · Repertório da banda/DJ
-- Cole no Supabase: SQL Editor > New query > Run (depois do 004).
--
-- Cada banda/DJ tem uma lista de músicas que toca. A plateia vê essas
-- músicas primeiro na busca, mas continua podendo pedir qualquer outra.
-- =====================================================================

create table if not exists public.songs (
  id          uuid primary key default gen_random_uuid(),
  band_id     uuid not null references public.bands(id) on delete cascade,
  song        text not null check (char_length(song) between 1 and 100),
  artist      text not null default '' check (char_length(artist) <= 80),
  created_at  timestamptz not null default now()
);
create unique index if not exists songs_band_song_uq on public.songs (band_id, public.norm(song));

alter table public.songs enable row level security;
drop policy if exists "repertorio visivel" on public.songs;
create policy "repertorio visivel" on public.songs for select using (true);
-- Sem insert/update/delete direto: só as funções abaixo escrevem.

-- Adiciona várias músicas de uma vez: p_items = [{"song":"...","artist":"..."}, ...]
-- Repetidas (mesmo nome, sem acento/maiúscula) são ignoradas. Limite: 1.500 por banda.
create or replace function public.add_songs(p_items jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare n_before int; n_after int; it jsonb; s text; a text;
begin
  if not is_real_user() then raise exception 'precisa_login'; end if;
  if not exists (select 1 from bands where id = auth.uid()) then raise exception 'precisa_banda'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 1500 then raise exception 'lista_invalida'; end if;
  select count(*) into n_before from songs where band_id = auth.uid();
  for it in select * from jsonb_array_elements(p_items) loop
    s := left(trim(coalesce(it->>'song', '')), 100);
    a := left(trim(coalesce(it->>'artist', '')), 80);
    continue when s = '';
    insert into songs (band_id, song, artist) values (auth.uid(), s, a)
    on conflict (band_id, norm(song)) do nothing;
  end loop;
  select count(*) into n_after from songs where band_id = auth.uid();
  if n_after > 1500 then raise exception 'limite_repertorio'; end if;
  return n_after - n_before;
end $$;

create or replace function public.remove_song(p_song uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_real_user() then raise exception 'precisa_login'; end if;
  delete from songs where id = p_song and band_id = auth.uid();
end $$;

create or replace function public.clear_songs() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_real_user() then raise exception 'precisa_login'; end if;
  delete from songs where band_id = auth.uid();
end $$;

grant execute on function public.add_songs(jsonb), public.remove_song(uuid), public.clear_songs() to authenticated;
