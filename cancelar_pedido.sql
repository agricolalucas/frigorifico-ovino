alter table public.ovino_sales_orders
  add column cancelled_at timestamptz,
  add column cancelled_by uuid;

grant update (cancelled_at) on public.ovino_sales_orders to authenticated;

create function public.ovino_guard_order_cancellation() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if old.cancelled_at is not null then
    raise exception 'Este pedido já está cancelado.' using errcode = '22023';
  end if;

  if new.cancelled_at is not null then
    if auth.uid() is null or (auth.jwt()->'app_metadata'->'frigorifico_admin') is distinct from 'true'::jsonb then
      raise exception 'Somente administradores podem cancelar pedidos.' using errcode = '42501';
    end if;
    if (new.buyer_id,new.payment_id,new.address,new.delivery,new.notes,new.items,new.issued_at)
      is distinct from (old.buyer_id,old.payment_id,old.address,old.delivery,old.notes,old.items,old.issued_at) then
      raise exception 'Conclua a edição ou emissão antes de cancelar o pedido.' using errcode = '22023';
    end if;
    new.cancelled_at := statement_timestamp();
    new.cancelled_by := auth.uid();
  end if;
  return new;
end;
$$;

revoke all on function public.ovino_guard_order_cancellation() from public, anon, authenticated;

create trigger ovino_guard_order_cancellation
  before update on public.ovino_sales_orders
  for each row execute function public.ovino_guard_order_cancellation();

notify pgrst, 'reload schema';
