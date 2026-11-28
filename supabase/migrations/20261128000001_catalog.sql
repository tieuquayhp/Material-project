-- Danh mục: công ty đề nghị, đơn vị, hạng mục, vật tư, nhà cung cấp (data-model.md)

create table public.companies (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,                       -- TV | VD | MT
  name text not null,
  number_suffix text not null,                     -- TV | BĐVĐ | BĐMT
  number_aliases text[] not null default '{}',
  number_format text not null default '{n}/{suffix}',
  reset_yearly boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.units (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  company_id uuid references public.companies(id), -- null: BDCC / BĐH / phòng TCT
  sees_all_companies boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.work_items (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  aliases text[] not null default '{}',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.materials (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  name text not null,
  unit text not null,
  "group" text,
  is_steel boolean not null default false,
  steel_length_m numeric check (steel_length_m is null or steel_length_m > 0),
  steel_unit_weight numeric check (steel_unit_weight is null or steel_unit_weight > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  code text unique,
  name text not null,
  tax_code text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
