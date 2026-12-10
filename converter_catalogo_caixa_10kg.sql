create or replace function public.ovino_fill_order_products() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  item jsonb;
  prod public.ovino_products%rowtype;
  lines jsonb := '[]'::jsonb;
  previous_unit text;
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

      previous_unit := null;
      if tg_op = 'UPDATE' then
        select previous->>'unit' into previous_unit
        from jsonb_array_elements(old.items) as entries(previous)
        where previous->>'product_id' = item->>'product_id'
          and previous->>'unit' in ('kg','un','cx')
          and (not (item ? 'unit') or previous->>'unit' = item->>'unit')
        order by (previous->>'unit' = prod.unit) desc, previous->>'unit'
        limit 1;
      end if;
      item := item || jsonb_build_object('product',prod.name,'code',prod.code,'unit',coalesce(previous_unit,prod.unit));
    end if;
    lines := lines || jsonb_build_array(item);
  end loop;
  new.items := lines;
  return new;
end;
$$;

do $conversion$
begin
  if exists (select 1 from public.ovino_products where unit not in ('kg','cx')) then
    raise exception 'Há produto com unidade sem conversão de preço por kg.';
  end if;
  update public.ovino_products
  set unit = 'cx', box_weight_kg = 10,
      unit_price = unit_price * 10,
      table_2_unit_price = table_2_unit_price * 10,
      table_3_unit_price = table_3_unit_price * 10
  where unit = 'kg';
  update public.ovino_products
  set box_weight_kg = 10
  where unit = 'cx' and box_weight_kg is distinct from 10;
end;
$conversion$;
