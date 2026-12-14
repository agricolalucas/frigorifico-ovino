create policy ovino_orders_employee_read
  on public.ovino_sales_orders for select to authenticated
  using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario') = 'true'::jsonb);
