create policy ovino_buyers_employee_insert on public.ovino_buyers for insert to authenticated with check (created_by=(select auth.uid()) and (select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
create policy ovino_price_tables_employee_read on public.ovino_price_tables for select to authenticated using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
create policy ovino_cnae_employee_read on public.ovino_cnae for select to authenticated using ((select auth.jwt()->'app_metadata'->'frigorifico_funcionario')='true'::jsonb);
notify pgrst,'reload schema';
