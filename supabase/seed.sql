-- Example company for local development, screenshots and trying the app out. Loaded by
-- `npx supabase db reset` (and the first `npx supabase start`) after the migrations.
--
-- Everything here is made up: "Bluegate Example Ltd" is not a real company. Never put a real
-- person, NIC number or company's data in this file; it is committed and will be public.
--
-- The SQL test suites in supabase/tests do not rely on these rows: each one creates what it
-- needs inside its own transaction.

update public.settings set value = '"Bluegate Example Ltd"' where key = 'company_name';

insert into public.departments (name) values
  ('Admin'), ('Finance'), ('Operations'), ('Sales'), ('IT');

-- Mice come from stock: ticking Mouse at issue takes one out, returning it puts one back.
insert into public.stock_items (name, reorder_level) values ('Optical mouse', 10);
update public.accessory_types
set stock_item_id = (select id from public.stock_items where name = 'Optical mouse')
where name = 'Mouse';
