-- 편집 잠금 : 곡·플레이리스트를 고치려면 비밀번호가 필요하게 바꿉니다. 보기는 그대로 누구나 됩니다.
-- Supabase 대시보드 > SQL Editor 에서 실행하세요. 다시 실행해도 됩니다.
--
-- 비밀번호는 오사카 여행 페이지와 같은 것을 씁니다 (trip_check 함수 = OsakaTrip 저장소의 setup.sql).
-- 비밀번호를 바꾸려면 SQL Editor 에서:  select trip_set_password('새 비밀번호');

-- 페이지(공개 키)에서 표를 직접 고치는 길을 막음. 읽기는 그대로.
revoke insert, update, delete, truncate on public.songs, public.playlists, public.playlist_songs from anon, authenticated;

-- 고치는 일은 전부 이 함수로만. 비밀번호가 틀리면 null
--   song_add     {artist, artist_korean, original_title, title_korean, dam, joysound}  -> 추가된 곡
--   song_lyrics  {id, lyrics}                                                          -> 고친 곡
--   song_del     {id}
--   artist_del   {artist}             그 가수의 곡 전부 삭제
--   list_add     {name}               -> 만든 리스트
--   list_rename  {id, name}
--   list_del     {id}
--   list_songs   {id, add:[곡 id…], remove:[곡 id…]}
create or replace function public.karaoke_write(pw text, op text, arg jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $fn$
declare
  r   jsonb;
  a   jsonb := coalesce(arg, '{}'::jsonb);
  nm  text  := nullif(btrim(a->>'name'), '');
  rid bigint := (a->>'id')::bigint;
begin
  if not public.trip_check(pw) then
    return null;
  end if;
  case op
    when 'song_add' then
      if nullif(btrim(a->>'artist'), '') is null or nullif(btrim(a->>'original_title'), '') is null then
        raise exception 'artist and title are required';
      end if;
      insert into public.songs as s (artist, artist_korean, original_title, title_korean, dam, joysound)
      values (btrim(a->>'artist'), nullif(btrim(a->>'artist_korean'), ''), btrim(a->>'original_title'),
              nullif(btrim(a->>'title_korean'), ''), nullif(btrim(a->>'dam'), ''), nullif(btrim(a->>'joysound'), ''))
      returning to_jsonb(s) into r;
    when 'song_lyrics' then
      update public.songs s set lyrics = nullif(a->>'lyrics', '') where s.id = rid returning to_jsonb(s) into r;
      if r is null then raise exception 'song not found'; end if;
    when 'song_del' then
      delete from public.songs s where s.id = rid;
    when 'artist_del' then
      delete from public.songs s where s.artist = a->>'artist';
    when 'list_add' then
      if nm is null then raise exception 'name is required'; end if;
      insert into public.playlists as p (name) values (nm) returning to_jsonb(p) into r;
    when 'list_rename' then
      if nm is null then raise exception 'name is required'; end if;
      update public.playlists p set name = nm where p.id = rid;
    when 'list_del' then
      delete from public.playlists p where p.id = rid;
    when 'list_songs' then
      insert into public.playlist_songs (playlist_id, song_id)
      select rid, x::bigint from jsonb_array_elements_text(coalesce(a->'add', '[]'::jsonb)) x
      on conflict do nothing;
      delete from public.playlist_songs ps
      where ps.playlist_id = rid
        and ps.song_id in (select x::bigint from jsonb_array_elements_text(coalesce(a->'remove', '[]'::jsonb)) x);
    else
      raise exception 'unknown op: %', op;
  end case;
  return coalesce(r, 'true'::jsonb);
end
$fn$;

revoke execute on function public.karaoke_write(text, text, jsonb) from public;
grant execute on function public.karaoke_write(text, text, jsonb) to anon, authenticated;

-- API(PostgREST)가 새 함수를 바로 알아보게 함
notify pgrst, 'reload schema';
