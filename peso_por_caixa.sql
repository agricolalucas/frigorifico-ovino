alter table public.ovino_products
  add column box_weight_kg numeric,
  add constraint ovino_products_box_weight_check check (
    box_weight_kg is null or (
      unit = 'cx' and box_weight_kg > 0 and box_weight_kg <= 999999
      and box_weight_kg = round(box_weight_kg, 3)
    )
  );

grant insert (box_weight_kg), update (box_weight_kg) on public.ovino_products to authenticated;

create function public.ovino_snapshot_order_box_weights() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  item jsonb;
  lines jsonb := '[]'::jsonb;
  weight_kg numeric;
  previous_items jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(new.items) is distinct from 'array' then return new; end if;
  if jsonb_array_length(new.items) not between 1 and 50 then return new; end if;
  if tg_op = 'UPDATE' then previous_items := old.items; end if;

  for item in select value from jsonb_array_elements(new.items) loop
    weight_kg := null;
    if item->>'unit' = 'cx' and jsonb_typeof(item->'qty') = 'number' then
      -- A weight previously saved for the same product remains valid when editing.
      select (previous->>'box_weight_kg')::numeric into weight_kg
      from jsonb_array_elements(previous_items) as entries(previous)
      where previous->>'unit' = 'cx'
        and previous->>'product_id' is not distinct from item->>'product_id'
        and previous->>'code' is not distinct from item->>'code'
        and jsonb_typeof(previous->'box_weight_kg') = 'number'
        and previous->'box_weight_kg' = item->'box_weight_kg'
      limit 1;

      if weight_kg is null then
        select product.box_weight_kg into weight_kg
        from public.ovino_products product
        where product.unit = 'cx' and product.code = item->>'code'
          and (not (item ? 'product_id') or product.id::text = item->>'product_id');
      end if;
    end if;

    item := item - 'box_weight_kg' - 'qty_kg';
    if weight_kg is not null then
      item := item || jsonb_build_object(
        'box_weight_kg', weight_kg,
        'qty_kg', round((item->>'qty')::numeric * weight_kg, 3)
      );
    end if;
    lines := lines || jsonb_build_array(item);
  end loop;
  new.items := lines;
  return new;
end;
$$;

revoke execute on function public.ovino_snapshot_order_box_weights() from public, anon, authenticated;

-- Alphabetical order places this trigger after product lookup and before validation.
create trigger ovino_snapshot_order_box_weights
  before insert or update of items on public.ovino_sales_orders
  for each row execute function public.ovino_snapshot_order_box_weights();

notify pgrst, 'reload schema';
