-- Persistência das pesagens individuais sem alterar o histórico ou permissões de linhas.
alter table public.ovino_order_shipments add column if not exists unit_weights_kg jsonb;
grant insert (unit_weights_kg), update (unit_weights_kg) on public.ovino_order_shipments to authenticated;

create or replace function public.ovino_validate_order_shipment() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  sales_order public.ovino_sales_orders%rowtype;
  weight jsonb;
  kg numeric;
  item_index integer;
  item jsonb;
  unit_weights jsonb;
  unit_weight jsonb;
  unit_sum numeric;
  qty numeric;
begin
  select * into sales_order from public.ovino_sales_orders where id = new.order_id;
  if not found or sales_order.cancelled_at is not null then
    raise exception 'Selecione um pedido ativo.' using errcode = '22023';
  end if;
  if tg_op = 'INSERT' then
    if sales_order.revision is distinct from new.order_revision then
      raise exception 'O pedido mudou. Atualize a lista e reabra o embarque.' using errcode = '22023';
    end if;
    new.items := sales_order.items;
  else
    new.revision := old.revision + 1;
  end if;
  if jsonb_typeof(new.weights_kg) is distinct from 'array' then
    raise exception 'Informe o peso real de cada item.' using errcode = '22023';
  end if;
  if jsonb_array_length(new.weights_kg) <> jsonb_array_length(new.items) then
    raise exception 'Informe o peso real de cada item.' using errcode = '22023';
  end if;
  new.total_kg := 0;
  for weight in select value from jsonb_array_elements(new.weights_kg) loop
    if jsonb_typeof(weight) is distinct from 'number' then
      raise exception 'Informe o peso real de cada item.' using errcode = '22023';
    end if;
    kg := weight::numeric;
    if kg < 0 or kg > 999999 or kg <> round(kg, 3) then
      raise exception 'Confira os pesos e use até três casas decimais.' using errcode = '22023';
    end if;
    new.total_kg := new.total_kg + kg;
  end loop;
  -- Individual weights are optional only for shipments saved before the feature.
  if tg_op = 'UPDATE' then
    if old.unit_weights_kg is not null and new.unit_weights_kg is null then
      raise exception 'Preserve os pesos individuais já lançados.' using errcode = '22023';
    end if;
  end if;
  if new.unit_weights_kg is not null then
    if jsonb_typeof(new.unit_weights_kg) is distinct from 'array' then
      raise exception 'Informe os pesos individuais por item.' using errcode = '22023';
    end if;
    if jsonb_array_length(new.unit_weights_kg) <> jsonb_array_length(new.items) then
      raise exception 'Informe os pesos individuais por item.' using errcode = '22023';
    end if;
    for item_index in 0..jsonb_array_length(new.items)-1 loop
      item := new.items->item_index;
      unit_weights := new.unit_weights_kg->item_index;
      if item->>'unit' = 'un' then
        qty := (item->>'qty')::numeric;
        if qty is null or qty < 1 or qty <> trunc(qty) or qty > 1000 then
          raise exception 'Confira a quantidade de unidades inteiras do item (1 a 1.000).' using errcode = '22023';
        end if;
        if jsonb_typeof(unit_weights) is distinct from 'array' then
          raise exception 'Informe o peso de cada unidade.' using errcode = '22023';
        end if;
        if jsonb_array_length(unit_weights) <> qty then
          raise exception 'Informe o peso de cada unidade.' using errcode = '22023';
        end if;
        unit_sum := 0;
        for unit_weight in select value from jsonb_array_elements(unit_weights) loop
          if jsonb_typeof(unit_weight) is distinct from 'number' then
            raise exception 'Informe o peso de cada unidade.' using errcode = '22023';
          end if;
          kg := unit_weight::numeric;
          if kg < 0 or kg > 999999 or kg <> round(kg,3) then
            raise exception 'Confira os pesos individuais (até três casas decimais).' using errcode = '22023';
          end if;
          unit_sum := unit_sum + kg;
        end loop;
        if unit_sum <> (new.weights_kg->item_index)::numeric then
          raise exception 'A soma dos pesos individuais difere do peso total do item.' using errcode = '22023';
        end if;
      elsif unit_weights is distinct from 'null'::jsonb then
        raise exception 'Pesos individuais são permitidos somente para produtos em unidades.' using errcode = '22023';
      end if;
    end loop;
  end if;
  if new.total_kg <= 0 then
    raise exception 'O peso total carregado precisa ser maior que zero.' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke execute on function public.ovino_validate_order_shipment() from public, anon, authenticated;
notify pgrst, 'reload schema';
