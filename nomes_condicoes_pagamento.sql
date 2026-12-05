alter table public.ovino_payment_terms drop constraint ovino_payment_terms_name_check;
alter table public.ovino_payment_terms add constraint ovino_payment_terms_name_check
  check (length(btrim(name)) between 1 and 160);
