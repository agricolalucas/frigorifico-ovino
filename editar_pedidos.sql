alter table public.ovino_sales_orders
  add column revision integer not null default 1,
  add column note_snapshot jsonb;

grant update (buyer_id,payment_id,address,delivery,notes,items) on public.ovino_sales_orders to authenticated;
drop policy ovino_orders_issue on public.ovino_sales_orders;
create policy ovino_orders_edit on public.ovino_sales_orders for update to authenticated
using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (issued_at is null and created_by = (select auth.uid())
    and (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb)
)
with check (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (issued_at is null and created_by = (select auth.uid())
    and (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb)
);

create function public.ovino_before_order_edit() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if new.issued_at is distinct from old.issued_at then
    if old.issued_at is not null or new.issued_at is null
      or (auth.jwt()->'app_metadata'->'frigorifico_admin') is distinct from 'true'::jsonb then
      raise exception 'A emissão da nota é exclusiva do administrador e só pode ser feita uma vez.' using errcode='42501';
    end if;
    if (new.buyer_id,new.payment_id,new.address,new.delivery,new.notes,new.items)
      is distinct from (old.buyer_id,old.payment_id,old.address,old.delivery,old.notes,old.items) then
      raise exception 'Salve a edição do pedido antes de emitir a nota.' using errcode='22023';
    end if;
    new.issued_at := statement_timestamp();
    new.note_snapshot := (to_jsonb(old)-'note_snapshot') || jsonb_build_object('issued_at',new.issued_at);
  elsif old.issued_at is not null and old.note_snapshot is null then
    new.note_snapshot := to_jsonb(old)-'note_snapshot';
  end if;
  new.revision := old.revision+1;
  return new;
end;
$$;
revoke execute on function public.ovino_before_order_edit() from public, anon, authenticated;
create trigger ovino_before_order_edit before update on public.ovino_sales_orders
  for each row execute function public.ovino_before_order_edit();

create trigger ovino_fill_order_products_edit before update of items on public.ovino_sales_orders
  for each row execute function public.ovino_fill_order_products();
create trigger ovino_fill_order_buyer_edit before update of buyer_id on public.ovino_sales_orders
  for each row when (old.buyer_id is distinct from new.buyer_id or old.buyer_snapshot is null)
  execute function public.ovino_fill_order_buyer();
create trigger ovino_fill_order_payment_edit before update of payment_id on public.ovino_sales_orders
  for each row when (old.payment_id is distinct from new.payment_id)
  execute function public.ovino_fill_order_payment();

create or replace function public.ovino_validate_sales_order() returns trigger
language plpgsql security invoker set search_path = ''
as $$
declare
  item jsonb;
  qty numeric;
  price numeric;
begin
  if tg_op = 'UPDATE' and new.items is not distinct from old.items then return new; end if;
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
