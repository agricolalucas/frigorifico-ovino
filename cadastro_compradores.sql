create table public.ovino_buyers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 160),
  document text not null default '' check (document ~ '^([0-9]{11}|[0-9]{14})?$'),
  phone text not null default '' check (length(phone) <= 45),
  email text not null default '' check (length(email) <= 110),
  search_name text generated always as (
    translate(lower(name),'áàâãäéèêëíìîïóòôõöúùûüç','aaaaaeeeeiiiiooooouuuuc')
  ) stored,
  identity_key text generated always as (
    case when document <> '' then 'doc:' || document
      else 'nome:' || translate(lower(btrim(name)),'áàâãäéèêëíìîïóòôõöúùûüç','aaaaaeeeeiiiiooooouuuuc') end
  ) stored unique
);
alter table public.ovino_buyers enable row level security;
revoke all on public.ovino_buyers from public, anon, authenticated;
grant select on public.ovino_buyers to authenticated;
grant insert (name,document,phone,email), update (name,document,phone,email) on public.ovino_buyers to authenticated;
create policy ovino_buyers_read on public.ovino_buyers for select to authenticated using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_buyers_create on public.ovino_buyers for insert to authenticated with check (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_buyers_admin_update on public.ovino_buyers for update to authenticated
  using ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb)
  with check ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);

alter table public.ovino_sales_orders add column buyer_id uuid references public.ovino_buyers(id);
grant insert (buyer_id) on public.ovino_sales_orders to authenticated;

create function public.ovino_fill_order_buyer() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  customer public.ovino_buyers%rowtype;
begin
  if new.buyer_id is null then
    return new;
  end if;
  select * into customer from public.ovino_buyers where id = new.buyer_id;
  if not found then
    raise exception 'Selecione um comprador cadastrado.' using errcode = '22023';
  end if;
  new.buyer := customer.name;
  new.document := customer.document;
  new.contact := concat_ws(' · ', nullif(customer.phone,''), nullif(customer.email,''));
  return new;
end;
$$;
revoke execute on function public.ovino_fill_order_buyer() from public, anon, authenticated;
create trigger ovino_fill_order_buyer before insert on public.ovino_sales_orders
  for each row execute function public.ovino_fill_order_buyer();
