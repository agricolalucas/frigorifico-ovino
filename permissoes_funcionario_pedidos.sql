create policy ovino_buyers_employee_read on public.ovino_buyers for select to authenticated using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
create policy ovino_products_employee_read on public.ovino_products for select to authenticated using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
create policy ovino_terms_employee_read on public.ovino_payment_terms for select to authenticated using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
create policy ovino_orders_employee_insert on public.ovino_sales_orders for insert to authenticated with check (created_by=(select auth.uid()) and (select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
notify pgrst,'reload schema';
