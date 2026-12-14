begin;

create schema frigovino_private;
revoke all on schema frigovino_private from public;
grant usage on schema frigovino_private to authenticated;

create table frigovino_private.company_accesses (
  id uuid primary key,
  company text not null,
  login text not null,
  email text not null,
  contact text not null,
  password_id uuid not null unique,
  created_at timestamptz not null default now()
);

alter table frigovino_private.company_accesses enable row level security;

create function frigovino_private.company_accesses(
  action text, entry_id uuid, company_name text, login_name text,
  access_password text, contact_email text, contact_name text
) returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  result jsonb;
begin
  if not exists (
    select 1
    from auth.users as account
    join auth.sessions as session on session.user_id = account.id
    where account.id = (select auth.uid())
      and session.id::text = (select auth.jwt()->>'session_id')
      and (session.not_after is null or session.not_after > now())
      and account.raw_app_meta_data->'frigorifico_admin' = 'true'::jsonb
  ) then
    raise exception 'A Base de Acessos é exclusiva para administradores.' using errcode = '42501';
  end if;

  case action
    when 'list' then
      select coalesce(jsonb_agg(
        jsonb_build_object('id', id, 'company', company, 'login', login, 'email', email, 'contact', contact)
        order by lower(company), lower(login), id
      ), '[]'::jsonb)
      into result
      from frigovino_private.company_accesses;
    when 'create' then
      if entry_id is null
        or coalesce(length(btrim(company_name)), 0) not between 1 and 160
        or coalesce(length(btrim(login_name)), 0) not between 1 and 254
        or coalesce(length(btrim(contact_email)), 0) not between 1 and 254
        or btrim(contact_email) !~ '^[^[:space:]@]+@[^[:space:]@]+$'
        or coalesce(length(btrim(contact_name)), 0) not between 1 and 160
        or coalesce(length(access_password), 0) not between 1 and 1024 then
        raise exception 'Confira empresa, login, senha, e-mail e contato.' using errcode = '22023';
      end if;

      -- Serialize retries for this form submission before creating its encrypted secret.
      perform pg_advisory_xact_lock(hashtextextended('frigovino-access:' || entry_id::text, 0));
      if not exists (select 1 from frigovino_private.company_accesses where id = entry_id) then
        insert into frigovino_private.company_accesses (id, company, login, email, contact, password_id)
        values (entry_id, btrim(company_name), btrim(login_name), btrim(contact_email),
          btrim(contact_name), vault.create_secret(access_password));
      end if;
      result := jsonb_build_object('id', entry_id);
    when 'password' then
      select jsonb_build_object('password', secret.decrypted_secret)
      into result
      from frigovino_private.company_accesses as entry
      join vault.decrypted_secrets as secret on secret.id = entry.password_id
      where entry.id = entry_id;
      if result is null then
        raise exception 'Acesso não encontrado.' using errcode = '22023';
      end if;
    else
      raise exception 'Operação inválida.' using errcode = '22023';
  end case;

  return result;
end;
$function$;

create function public.ovino_company_accesses(
  action text, entry_id uuid default null, company_name text default null, login_name text default null,
  access_password text default null, contact_email text default null, contact_name text default null
) returns jsonb
language sql security invoker set search_path = ''
as $function$
  select frigovino_private.company_accesses(
    action, entry_id, company_name, login_name, access_password, contact_email, contact_name
  );
$function$;

revoke all on function frigovino_private.company_accesses(text, uuid, text, text, text, text, text) from public;
revoke all on function public.ovino_company_accesses(text, uuid, text, text, text, text, text) from public, anon;
grant execute on function frigovino_private.company_accesses(text, uuid, text, text, text, text, text) to authenticated;
grant execute on function public.ovino_company_accesses(text, uuid, text, text, text, text, text) to authenticated;

commit;
