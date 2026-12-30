-- دخول الأدمن بالباسورد بس، من غير إيميل.
-- الدالة دي بتقارن الباسورد بهاش باسورد حساب الأدمن في Supabase Auth،
-- وبترجّع إيميل الأدمن بس لو الباسورد صح، عشان الصفحة تسجّل دخول
-- Supabase Auth بجلسة حقيقية. الإيميل والباسورد مش مكتوبين في أي ملف.
-- اتنفذت في مشروع Supabase بتاع physio13، وإعادة تشغيلها آمنة.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table if not exists private.physio_admin_login_attempts (
  id bigint generated always as identity primary key,
  ip text not null,
  attempted_at timestamptz not null default now(),
  success boolean not null default false
);
create index if not exists physio_admin_login_attempts_ip_time_idx
  on private.physio_admin_login_attempts (ip, attempted_at desc);
alter table private.physio_admin_login_attempts enable row level security;
revoke all on table private.physio_admin_login_attempts from public, anon, authenticated;

create or replace function public.physio_admin_signin_email(p_password text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip text;
  v_ip_failures integer;
  v_total_failures integer;
  v_email text;
begin
  if p_password is null or length(p_password) = 0 or length(p_password) > 200 then
    return null;
  end if;

  v_ip := coalesce(
    nullif(btrim(split_part(coalesce((coalesce(nullif(current_setting('request.headers', true), ''), '{}')::json ->> 'x-forwarded-for'), ''), ',', 1)), ''),
    'unknown'
  );

  delete from private.physio_admin_login_attempts
  where attempted_at < now() - interval '1 day';

  select count(*) filter (where ip = v_ip), count(*)
    into v_ip_failures, v_total_failures
  from private.physio_admin_login_attempts
  where success = false
    and attempted_at > now() - interval '15 minutes';

  if v_ip_failures >= 10 or v_total_failures >= 100 then
    raise exception 'too many attempts' using errcode = 'P0001';
  end if;

  select u.email into v_email
  from auth.users u
  join public.admin_allowlist a on lower(a.email) = lower(u.email)
  where coalesce(u.encrypted_password, '') <> ''
    and u.encrypted_password = extensions.crypt(p_password, u.encrypted_password)
  limit 1;

  insert into private.physio_admin_login_attempts (ip, success)
  values (v_ip, v_email is not null);

  if v_email is null then
    perform pg_sleep(0.5);
  end if;

  return v_email;
end;
$$;

revoke all on function public.physio_admin_signin_email(text) from public;
grant execute on function public.physio_admin_signin_email(text) to anon, authenticated;
