create table public.ovino_payment_terms (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 100),
  kind text not null check (kind in ('pix','prazo','avista')),
  days integer[] not null check (cardinality(days) between 1 and 24),
  check ((kind <> 'avista' or days = array[0]) and (kind <> 'prazo' or 0 < any(days)))
);
create unique index ovino_payment_terms_name on public.ovino_payment_terms (lower(btrim(name)));

create function public.ovino_validate_payment_days() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if exists (select 1 from unnest(new.days) as day where day is null or day not between 0 and 3650)
    or (select count(distinct day) from unnest(new.days) as day) <> cardinality(new.days) then
    raise exception 'Informe prazos diferentes, de 0 a 3650 dias.' using errcode = '22023';
  end if;
  new.days := array(select day from unnest(new.days) as day order by day);
  return new;
end;
$$;
revoke execute on function public.ovino_validate_payment_days() from public, anon, authenticated;
create trigger ovino_validate_payment_days before insert or update on public.ovino_payment_terms
  for each row execute function public.ovino_validate_payment_days();

alter table public.ovino_payment_terms enable row level security;
revoke all on public.ovino_payment_terms from public, anon, authenticated;
grant select, insert (name,kind,days), update (name,kind,days) on public.ovino_payment_terms to authenticated;
create policy ovino_terms_read on public.ovino_payment_terms for select to authenticated using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_terms_create on public.ovino_payment_terms for insert to authenticated with check (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_terms_admin_update on public.ovino_payment_terms for update to authenticated
  using ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb)
  with check ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);

insert into public.ovino_payment_terms(name,kind,days) values
  ('Pix à vista','pix',array[0]), ('À vista','avista',array[0]), ('A prazo em 30 dias','prazo',array[30]);

alter table public.ovino_sales_orders
  add column payment_id uuid references public.ovino_payment_terms(id),
  add column payment_schedule jsonb not null default '[]'::jsonb;
grant insert (payment_id) on public.ovino_sales_orders to authenticated;

create function public.ovino_fill_order_payment() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  term public.ovino_payment_terms%rowtype;
  base_date date;
begin
  if new.payment_id is null then return new; end if;
  select * into term from public.ovino_payment_terms where id = new.payment_id;
  if not found then raise exception 'Selecione uma condição de pagamento cadastrada.' using errcode = '22023'; end if;
  base_date := (new.created_at at time zone 'America/Cuiaba')::date;
  new.payment := term.name;
  select jsonb_agg(jsonb_build_object('days',day,'due',base_date + day) order by day)
    into new.payment_schedule from unnest(term.days) as day;
  return new;
end;
$$;
revoke execute on function public.ovino_fill_order_payment() from public, anon, authenticated;
create trigger ovino_fill_order_payment before insert on public.ovino_sales_orders
  for each row execute function public.ovino_fill_order_payment();
