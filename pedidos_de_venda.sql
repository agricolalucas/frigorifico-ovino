create table public.ovino_sales_orders (
  id uuid primary key,
  number bigint generated always as identity unique,
  created_by uuid not null default auth.uid(),
  representative text not null default (auth.jwt()->>'email'),
  created_at timestamptz not null default now(),
  buyer text not null check (length(btrim(buyer)) between 1 and 160),
  document text not null default '' check (document ~ '^([0-9]{11}|[0-9]{14})?$'),
  contact text not null default '' check (length(contact) <= 160),
  address text not null default '' check (length(address) <= 350),
  payment text not null check (length(btrim(payment)) between 1 and 160),
  delivery date,
  notes text not null default '' check (length(notes) <= 2000),
  items jsonb not null,
  total numeric(16,2) not null,
  issued_at timestamptz
);
create index ovino_sales_orders_owner_idx on public.ovino_sales_orders (created_by, number desc);
alter table public.ovino_sales_orders enable row level security;

create function public.ovino_validate_sales_order() returns trigger
language plpgsql security invoker set search_path = ''
as $$
declare
  item jsonb;
  qty numeric;
  price numeric;
begin
  if tg_op = 'UPDATE' then
    new.issued_at := statement_timestamp();
    return new;
  end if;
  if jsonb_typeof(new.items) <> 'array' then
    raise exception 'Informe os produtos do pedido.' using errcode = '22023';
  end if;
  if jsonb_array_length(new.items) not between 1 and 50 then
    raise exception 'Informe de 1 a 50 produtos.' using errcode = '22023';
  end if;
  new.total := 0;
  for item in select value from jsonb_array_elements(new.items) loop
    if coalesce(length(btrim(item->>'product')), 0) not between 1 and 160
      or coalesce(item->>'unit','') not in ('kg','un','cx')
      or jsonb_typeof(item->'qty') is distinct from 'number'
      or jsonb_typeof(item->'price') is distinct from 'number' then
      raise exception 'Confira o produto e a unidade.' using errcode = '22023';
    end if;
    qty := (item->>'qty')::numeric;
    price := (item->>'price')::numeric;
    if qty <= 0 or qty > 999999 or qty <> round(qty,3)
      or (item->>'unit' <> 'kg' and qty <> trunc(qty))
      or price <= 0 or price > 999999 or price <> round(price,2) then
      raise exception 'Confira as quantidades e os preços.' using errcode = '22023';
    end if;
    new.total := new.total + round(qty * price,2);
  end loop;
  if new.total <= 0 then
    raise exception 'O valor total precisa ser de pelo menos R$ 0,01.' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke execute on function public.ovino_validate_sales_order() from public, anon, authenticated;
create trigger ovino_validate_sales_order before insert or update on public.ovino_sales_orders
  for each row execute function public.ovino_validate_sales_order();

revoke all on public.ovino_sales_orders from public, anon, authenticated;
grant select on public.ovino_sales_orders to authenticated;
grant insert (id,buyer,document,contact,address,payment,delivery,notes,items) on public.ovino_sales_orders to authenticated;
grant update (issued_at) on public.ovino_sales_orders to authenticated;

create policy ovino_orders_read on public.ovino_sales_orders for select to authenticated using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or ((select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb and created_by = (select auth.uid()))
);
create policy ovino_orders_insert on public.ovino_sales_orders for insert to authenticated with check (
  created_by = (select auth.uid()) and (
    (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
    or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
  )
);
create policy ovino_orders_issue on public.ovino_sales_orders for update to authenticated
  using (issued_at is null and (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb)
  with check (issued_at is not null and (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);
