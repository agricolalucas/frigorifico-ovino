create table public.ovino_products (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[0-9]{5}$'),
  name text not null check (length(btrim(name)) between 1 and 160),
  search_name text generated always as (
    translate(lower(btrim(name)), 'áàâãäéèêëíìîïóòôõöúùûüç', 'aaaaaeeeeiiiiooooouuuuc')
  ) stored unique,
  unit text not null check (unit in ('kg','un','cx'))
);
alter table public.ovino_products enable row level security;
revoke all on public.ovino_products from public, anon, authenticated;
grant select, insert (code,name,unit), update (name,unit) on public.ovino_products to authenticated;

create policy ovino_products_read on public.ovino_products for select to authenticated using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_products_create on public.ovino_products for insert to authenticated with check (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_products_admin_update on public.ovino_products for update to authenticated
  using ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb)
  with check ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);

create function public.ovino_fill_order_products() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  item jsonb;
  prod public.ovino_products%rowtype;
  lines jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(new.items) is distinct from 'array' then return new; end if;
  if jsonb_array_length(new.items) not between 1 and 50 then return new; end if;
  for item in select value from jsonb_array_elements(new.items) loop
    if item ? 'product_id' then
      if coalesce(item->>'product_id','') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
        raise exception 'Selecione um produto cadastrado.' using errcode = '22023';
      end if;
      select * into prod from public.ovino_products where id = (item->>'product_id')::uuid;
      if not found then
        raise exception 'Selecione um produto cadastrado.' using errcode = '22023';
      end if;
      item := item || jsonb_build_object('product',prod.name,'code',prod.code,'unit',prod.unit);
    end if;
    lines := lines || jsonb_build_array(item);
  end loop;
  new.items := lines;
  return new;
end;
$$;
revoke execute on function public.ovino_fill_order_products() from public, anon, authenticated;
create trigger ovino_fill_order_products before insert on public.ovino_sales_orders
  for each row execute function public.ovino_fill_order_products();
