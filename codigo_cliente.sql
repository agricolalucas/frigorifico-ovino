alter table public.ovino_buyers
  add column customer_code integer generated always as identity,
  add constraint ovino_buyers_customer_code_key unique (customer_code);
