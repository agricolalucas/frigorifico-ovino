alter table public.ovino_products
  add column unit_weight_kg numeric,
  add constraint ovino_products_unit_weight_check check (
    unit_weight_kg is null or (
      unit = 'un' and unit_weight_kg > 0 and unit_weight_kg <= 999999
      and unit_weight_kg = round(unit_weight_kg, 3)
    )
  );

grant insert (unit_weight_kg), update (unit_weight_kg) on public.ovino_products to authenticated;

create or replace function public.ovino_snapshot_order_box_weights() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  item jsonb;
  lines jsonb := '[]'::jsonb;
  weight_kg numeric;
  item_unit text;
  weight_key text;
  previous_items jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(new.items) is distinct from 'array' then return new; end if;
  if jsonb_array_length(new.items) not between 1 and 50 then return new; end if;
  if tg_op = 'UPDATE' then previous_items := old.items; end if;

  for item in select value from jsonb_array_elements(new.items) loop
    weight_kg := null;
    item_unit := item->>'unit';
    weight_key := case item_unit when 'cx' then 'box_weight_kg' when 'un' then 'unit_weight_kg' end;
    if weight_key is not null and jsonb_typeof(item->'qty') = 'number' then
      -- A weight previously saved for the same product remains valid when editing.
      select (previous->>weight_key)::numeric into weight_kg
      from jsonb_array_elements(previous_items) as entries(previous)
      where previous->>'unit' = item_unit
        and previous->>'product_id' is not distinct from item->>'product_id'
        and previous->>'code' is not distinct from item->>'code'
        and jsonb_typeof(previous->weight_key) = 'number'
        and previous->weight_key = item->weight_key
      limit 1;

      if weight_kg is null then
        select case item_unit when 'cx' then product.box_weight_kg else product.unit_weight_kg end into weight_kg
        from public.ovino_products product
        where product.unit = item_unit and product.code = item->>'code'
          and (not (item ? 'product_id') or product.id::text = item->>'product_id');
      end if;
    end if;

    item := item - 'box_weight_kg' - 'unit_weight_kg' - 'qty_kg';
    if weight_kg is not null then
      item := item || jsonb_build_object(
        weight_key, weight_kg,
        'qty_kg', round((item->>'qty')::numeric * weight_kg, 3)
      );
    end if;
    lines := lines || jsonb_build_array(item);
  end loop;
  new.items := lines;
  return new;
end;
$$;

notify pgrst, 'reload schema';
