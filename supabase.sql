-- DRIP STORE : schema complet (a coller dans Supabase > SQL Editor > Run)
create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'customer' check (role in ('admin','customer'))
);

create or replace function public.is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id) values (new.id) on conflict do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  name_fr text not null,
  name_ar text not null,
  slug text not null unique,
  created_at timestamptz not null default now()
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid references public.categories(id) on delete set null,
  slug text not null unique,
  name_fr text not null,
  name_ar text,
  description_fr text,
  description_ar text,
  price numeric(10,2) not null check (price >= 0),
  discount_price numeric(10,2) check (discount_price is null or (discount_price >= 0 and discount_price < price)),
  is_active boolean not null default true,
  is_new boolean not null default false,
  created_at timestamptz not null default now()
);
create index on public.products (category_id);
create index on public.products (created_at desc);

create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  url text not null,
  position int not null default 0
);
create index on public.product_images (product_id);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  size text not null,
  color text not null default '',
  stock int not null default 0 check (stock >= 0),
  unique (product_id, size, color)
);
create index on public.product_variants (product_id);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  phone text not null,
  city text not null,
  address text not null,
  created_at timestamptz not null default now()
);

create table public.orders (
  id bigint generated always as identity primary key,
  customer_id uuid not null references public.customers(id),
  status text not null default 'pending'
    check (status in ('pending','confirmed','preparing','shipped','delivered','cancelled')),
  subtotal numeric(10,2) not null default 0,
  shipping_fee numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  payment_method text not null default 'COD' check (payment_method = 'COD'),
  created_at timestamptz not null default now()
);
create index on public.orders (status);
create index on public.orders (created_at desc);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id bigint not null references public.orders(id) on delete cascade,
  variant_id uuid references public.product_variants(id) on delete set null,
  name_snapshot text not null,
  size_snapshot text,
  color_snapshot text,
  price_snapshot numeric(10,2) not null,
  quantity int not null check (quantity > 0)
);
create index on public.order_items (order_id);

create table public.order_status_history (
  id uuid primary key default gen_random_uuid(),
  order_id bigint not null references public.orders(id) on delete cascade,
  status text not null,
  changed_at timestamptz not null default now()
);

create or replace function public.log_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.status is distinct from old.status then
    insert into public.order_status_history (order_id, status) values (new.id, new.status);
  end if;
  return new;
end $$;
create trigger trg_log_order_status after insert or update of status on public.orders
  for each row execute function public.log_order_status();

create table public.store_settings (
  id int primary key default 1 check (id = 1),
  name text not null default 'DRIP STORE',
  phone text,
  email text,
  instagram text,
  shipping_fee numeric(10,2) not null default 35,
  free_shipping_threshold numeric(10,2) not null default 0,
  delivery_info text
);
insert into public.store_settings (id) values (1);

create table public.newsletter_subscribers (
  id uuid primary key default gen_random_uuid(),
  email text not null unique check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  created_at timestamptz not null default now()
);

insert into public.categories (name_fr, name_ar, slug) values
  ('Homme','رجال','homme'),
  ('Femme','نساء','femme'),
  ('Accessoires','إكسسوارات','accessoires');

-- Commande securisee : prix et stock verifies cote serveur
create or replace function public.place_order(
  p_name text, p_phone text, p_city text, p_address text, p_items jsonb
) returns bigint
language plpgsql security definer set search_path = public as $$
declare
  v_customer uuid;
  v_order bigint;
  v_item record;
  v_var record;
  v_price numeric(10,2);
  v_subtotal numeric(10,2) := 0;
  v_fee numeric(10,2);
  v_free numeric(10,2);
begin
  p_name := btrim(coalesce(p_name,''));
  p_phone := regexp_replace(btrim(coalesce(p_phone,'')), '[\s.-]', '', 'g');
  p_city := btrim(coalesce(p_city,''));
  p_address := btrim(coalesce(p_address,''));

  if char_length(p_name) < 3 or char_length(p_name) > 100 then raise exception 'invalid_name'; end if;
  if p_phone !~ '^(\+212|0)[5-7][0-9]{8}$' then raise exception 'invalid_phone'; end if;
  if char_length(p_city) < 2 or char_length(p_city) > 60 then raise exception 'invalid_city'; end if;
  if char_length(p_address) < 8 or char_length(p_address) > 300 then raise exception 'invalid_address'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0
     or jsonb_array_length(p_items) > 30 then raise exception 'invalid_items'; end if;

  insert into customers (full_name, phone, city, address) values (p_name, p_phone, p_city, p_address)
    returning id into v_customer;
  insert into orders (customer_id) values (v_customer) returning id into v_order;

  for v_item in select * from jsonb_to_recordset(p_items) as x(variant_id uuid, quantity int) loop
    if v_item.variant_id is null or v_item.quantity is null or v_item.quantity < 1 or v_item.quantity > 10 then
      raise exception 'invalid_items';
    end if;
    select v.id, v.size, v.color, v.stock, p.name_fr, p.price, p.discount_price, p.is_active
      into v_var
      from product_variants v join products p on p.id = v.product_id
      where v.id = v_item.variant_id
      for update of v;
    if not found or not v_var.is_active then raise exception 'product_unavailable'; end if;
    if v_var.stock < v_item.quantity then raise exception 'out_of_stock'; end if;

    v_price := coalesce(v_var.discount_price, v_var.price);
    update product_variants set stock = stock - v_item.quantity where id = v_var.id;
    insert into order_items (order_id, variant_id, name_snapshot, size_snapshot, color_snapshot, price_snapshot, quantity)
      values (v_order, v_var.id, v_var.name_fr, v_var.size, v_var.color, v_price, v_item.quantity);
    v_subtotal := v_subtotal + v_price * v_item.quantity;
  end loop;

  select shipping_fee, free_shipping_threshold into v_fee, v_free from store_settings where id = 1;
  if v_free > 0 and v_subtotal >= v_free then v_fee := 0; end if;
  update orders set subtotal = v_subtotal, shipping_fee = v_fee, total = v_subtotal + v_fee where id = v_order;
  return v_order;
end $$;
revoke all on function public.place_order(text,text,text,text,jsonb) from public;
grant execute on function public.place_order(text,text,text,text,jsonb) to anon, authenticated;

-- Row Level Security
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_images enable row level security;
alter table public.product_variants enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_status_history enable row level security;
alter table public.store_settings enable row level security;
alter table public.newsletter_subscribers enable row level security;

create policy "profil perso" on public.profiles for select using (id = auth.uid());

create policy "categories lecture" on public.categories for select using (true);
create policy "categories admin" on public.categories for all using (public.is_admin()) with check (public.is_admin());

create policy "produits lecture" on public.products for select using (is_active);
create policy "produits admin" on public.products for all using (public.is_admin()) with check (public.is_admin());

create policy "images lecture" on public.product_images for select
  using (exists (select 1 from public.products p where p.id = product_id and p.is_active));
create policy "images admin" on public.product_images for all using (public.is_admin()) with check (public.is_admin());

create policy "variantes lecture" on public.product_variants for select
  using (exists (select 1 from public.products p where p.id = product_id and p.is_active));
create policy "variantes admin" on public.product_variants for all using (public.is_admin()) with check (public.is_admin());

create policy "clients admin" on public.customers for all using (public.is_admin()) with check (public.is_admin());
create policy "commandes admin" on public.orders for all using (public.is_admin()) with check (public.is_admin());
create policy "lignes admin" on public.order_items for all using (public.is_admin()) with check (public.is_admin());
create policy "historique admin" on public.order_status_history for select using (public.is_admin());

create policy "reglages lecture" on public.store_settings for select using (true);
create policy "reglages admin" on public.store_settings for update using (public.is_admin()) with check (public.is_admin());

create policy "newsletter inscription" on public.newsletter_subscribers for insert with check (true);
create policy "newsletter admin" on public.newsletter_subscribers for select using (public.is_admin());

-- Stockage des images
insert into storage.buckets (id, name, public) values ('products','products', true) on conflict (id) do nothing;
create policy "images produits lecture" on storage.objects for select using (bucket_id = 'products');
create policy "images produits ajout" on storage.objects for insert to authenticated
  with check (bucket_id = 'products' and public.is_admin());
create policy "images produits modif" on storage.objects for update to authenticated
  using (bucket_id = 'products' and public.is_admin());
create policy "images produits suppression" on storage.objects for delete to authenticated
  using (bucket_id = 'products' and public.is_admin());

-- APRES avoir cree votre compte admin dans Authentication > Users, executez :
-- update public.profiles set role = 'admin' where id = (select id from auth.users where email = 'VOTRE_EMAIL');
