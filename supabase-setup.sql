-- =====================================================================
--  عقارك يمنه (AqarakYimna) — إعداد قاعدة البيانات للتحديثات الجديدة
--  نفّذ هذا الملف مرة واحدة من: Supabase ← SQL Editor ← New query ← Run
--  آمن لإعادة التنفيذ (لن يكرر الأعمدة أو السياسات).
-- =====================================================================

-- 1) أعمدة التمويل في جدول العقارات
alter table public.properties add column if not exists is_featured    boolean     not null default false;
alter table public.properties add column if not exists featured_until timestamptz;
alter table public.properties add column if not exists featured_tier  text;      -- '7d' | '15d' | '30d'
alter table public.properties add column if not exists promo_status   text;      -- null | 'pending' | 'approved' | 'rejected'
alter table public.properties add column if not exists promo_receipt  text;      -- رابط صورة وصل التحويل

-- 1-ب) صفة المُعلن واسم المكتب/الشركة وأقرب نقطة دالة
alter table public.properties add column if not exists advertiser_type text;  -- مالك مباشر | مكتب عقار | شركة عقارات | مكلف بالاعلان
alter table public.properties add column if not exists office_name     text;  -- اسم المكتب أو الشركة (عند الحاجة)
alter table public.properties add column if not exists landmark        text;  -- أقرب نقطة دالة
alter table public.properties add column if not exists video_url       text;  -- رابط فيديو العقار (YouTube / Facebook / TikTok)
create index if not exists properties_expires_idx on public.properties (expires_at);
create index if not exists properties_office_idx on public.properties (lower(office_name));

create index if not exists properties_promo_status_idx on public.properties (promo_status);
create index if not exists properties_featured_idx     on public.properties (is_featured, featured_until);

-- 2) دالة تتحقق من أن المستخدم الحالي هو المدير
create or replace function public.is_admin() returns boolean
language sql stable as $$
  select coalesce(lower(auth.jwt() ->> 'email'), '') = 'zynly775@gmail.com';
$$;

-- 3) حماية أعمدة التمويل: لا يستطيع غير المدير تفعيل التمويل لنفسه
--    (صاحب الإعلان يستطيع فقط إرسال الطلب: promo_status = 'pending')
create or replace function public.protect_featured_cols() returns trigger
language plpgsql as $$
begin
  if public.is_admin() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.is_featured    := false;
    new.featured_until := null;
    new.promo_status   := null;
    new.promo_receipt  := null;
    new.featured_tier  := null;
  else
    new.is_featured    := old.is_featured;
    new.featured_until := old.featured_until;
    if new.promo_status is distinct from old.promo_status
       and new.promo_status is distinct from 'pending' then
      new.promo_status := old.promo_status;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_protect_featured on public.properties;
create trigger trg_protect_featured
  before insert or update on public.properties
  for each row execute function public.protect_featured_cols();

-- 4) سياسات RLS للعقارات (تُضاف إلى سياساتك الحالية؛ تعمل عندما يكون RLS مفعّلاً على الجدول)

drop policy if exists "owner can update own property" on public.properties;
create policy "owner can update own property" on public.properties
  for update to authenticated
  using  (lower(user_email) = lower(auth.jwt() ->> 'email'))
  with check (lower(user_email) = lower(auth.jwt() ->> 'email'));

drop policy if exists "admin can update any property" on public.properties;
create policy "admin can update any property" on public.properties
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admin can delete any property" on public.properties;
create policy "admin can delete any property" on public.properties
  for delete to authenticated
  using (public.is_admin());

-- 4-ب) صلاحية المدير لحذف الصور من المخزن (لزر «🧹 حذف جميع الإعلانات المنتهية»)
drop policy if exists "admin can delete property images" on storage.objects;
create policy "admin can delete property images" on storage.objects
  for delete to authenticated
  using (bucket_id = 'property-images' and public.is_admin());

-- 5) جدول الآراء والمقترحات ورسائل التواصل
create table if not exists public.feedback (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  kind        text not null default 'suggestion' check (kind in ('suggestion','contact')),
  name        text check (char_length(name) <= 60),
  category    text check (char_length(category) <= 60),
  subject     text check (char_length(subject) <= 120),
  contact     text check (char_length(contact) <= 100),
  message     text not null check (char_length(message) between 1 and 3000),
  user_email  text
);

alter table public.feedback enable row level security;

drop policy if exists "anyone can send feedback" on public.feedback;
create policy "anyone can send feedback" on public.feedback
  for insert to anon, authenticated
  with check (true);

drop policy if exists "admin can read feedback" on public.feedback;
create policy "admin can read feedback" on public.feedback
  for select to authenticated
  using (public.is_admin());

drop policy if exists "admin can delete feedback" on public.feedback;
create policy "admin can delete feedback" on public.feedback
  for delete to authenticated
  using (public.is_admin());

-- =====================================================================
--  ملاحظات:
--  • صور الوصولات تُرفع إلى نفس حاوية التخزين property-images داخل مجلد receipts/
--    (تعمل مع سياسة الرفع الحالية للصور).
--  • لتفعيل «تسجيل الدخول السريع عبر Google»:
--    Supabase ← Authentication ← Sign In / Providers ← Google ← Enable
--    وأدخل Client ID و Client Secret من Google Cloud Console، وأضف رابط موقعك في
--    Authentication ← URL Configuration ← Redirect URLs.
-- =====================================================================
