-- ============================================================================
-- نظام تتبع زيارات العملاء (Arabic Client Visit Tracking System)
-- مخطط قاعدة البيانات - PostgreSQL 14+
-- ملاحظة: أسماء الجداول والحقول عربية بناءً على طلب المواصفة، لذا تُستخدم
-- معرّفات مقتبَسة (quoted identifiers). لفرق تفضّل معرّفات إنجليزية داخليًا
-- (مع إبقاء التسميات العربية في واجهة المستخدم فقط)، راجع جدول التعيين في
-- نهاية هذا الملف.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto"; -- لتوليد UUID

-- ----------------------------------------------------------------------------
-- المستخدمون: يضم الأدوار الثلاثة (مندوب، مدير، موظف)
-- ----------------------------------------------------------------------------
CREATE TYPE دور_مستخدم AS ENUM ('مندوب', 'مدير', 'موظف');

CREATE TABLE "المستخدمون" (
    user_id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    "الاسم"             VARCHAR(150) NOT NULL,
    "البريد_الإلكتروني" VARCHAR(255) NOT NULL UNIQUE,
    "كلمة_المرور_مشفرة" TEXT NOT NULL,
    "الدور"             دور_مستخدم NOT NULL,
    "نشط"               BOOLEAN NOT NULL DEFAULT TRUE,
    "تاريخ_الإنشاء"     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- المندوبون: امتداد للمستخدم عندما "الدور" = 'مندوب'
-- ----------------------------------------------------------------------------
CREATE TABLE "المندوبون" (
    rep_id          UUID PRIMARY KEY REFERENCES "المستخدمون"(user_id) ON DELETE CASCADE,
    "المنطقة"       VARCHAR(100) NOT NULL,
    "رقم_الهاتف"    VARCHAR(30)
);

-- ----------------------------------------------------------------------------
-- العملاء
-- ----------------------------------------------------------------------------
CREATE TABLE "العملاء" (
    client_id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    "الاسم"             VARCHAR(200) NOT NULL,
    "العنوان"           TEXT NOT NULL,
    "المنطقة"           VARCHAR(100) NOT NULL,
    "خط_العرض"          DOUBLE PRECISION,   -- latitude
    "خط_الطول"          DOUBLE PRECISION,   -- longitude
    "رقم_الهاتف"        VARCHAR(30),
    "تم_الإنشاء_بواسطة" UUID REFERENCES "المستخدمون"(user_id),
    "تاريخ_الإنشاء"     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT chk_احداثيات_عميل CHECK (
        ("خط_العرض" IS NULL AND "خط_الطول" IS NULL) OR
        ("خط_العرض" BETWEEN -90 AND 90 AND "خط_الطول" BETWEEN -180 AND 180)
    )
);

CREATE INDEX idx_عملاء_المنطقة ON "العملاء" ("المنطقة");
CREATE INDEX idx_عملاء_الاسم ON "العملاء" USING gin (to_tsvector('simple', "الاسم"));

-- ----------------------------------------------------------------------------
-- الزيارات
-- ----------------------------------------------------------------------------
CREATE TYPE نوع_زيارة AS ENUM ('دورية', 'طارئة', 'تحصيل', 'عرض_منتج', 'أخرى');
CREATE TYPE حالة_زيارة AS ENUM ('قيد_التنفيذ', 'منتهية', 'ملغاة');
CREATE TYPE حالة_تحقق_الموقع AS ENUM ('مطابق', 'تنبيه', 'غير_متاح');

CREATE TABLE "الزيارات" (
    visit_id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    rep_id                      UUID NOT NULL REFERENCES "المندوبون"(rep_id),
    client_id                   UUID NOT NULL REFERENCES "العملاء"(client_id),
    "تاريخ_الزيارة"             DATE NOT NULL DEFAULT CURRENT_DATE,
    "وقت_البداية"               TIMESTAMPTZ NOT NULL DEFAULT now(),
    "وقت_النهاية"               TIMESTAMPTZ,
    "مدة_الزيارة"               INTEGER GENERATED ALWAYS AS (
        CASE WHEN "وقت_النهاية" IS NOT NULL
             THEN CEIL(EXTRACT(EPOCH FROM ("وقت_النهاية" - "وقت_البداية")) / 60)::INTEGER
             ELSE NULL END
    ) STORED,                                        -- بالدقائق
    "نوع_الزيارة"               نوع_زيارة NOT NULL DEFAULT 'دورية',
    "خط_عرض_تسجيل_الدخول"       DOUBLE PRECISION,
    "خط_طول_تسجيل_الدخول"       DOUBLE PRECISION,
    "المسافة_عن_العميل_متر"     DOUBLE PRECISION,     -- تُحسب في تطبيق/API عبر Haversine عند الإدخال
    "تحقق_الموقع"               حالة_تحقق_الموقع NOT NULL DEFAULT 'غير_متاح',
    "ملاحظات"                   TEXT,
    "الحالة"                    حالة_زيارة NOT NULL DEFAULT 'قيد_التنفيذ',
    "تاريخ_الإنشاء"             TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_زيارات_rep_تاريخ ON "الزيارات" (rep_id, "تاريخ_الزيارة");
CREATE INDEX idx_زيارات_client ON "الزيارات" (client_id);
CREATE INDEX idx_زيارات_تاريخ ON "الزيارات" ("تاريخ_الزيارة");

-- ----------------------------------------------------------------------------
-- التقييم: تقييم واحد كحد أقصى لكل زيارة، يُدخله مدير
-- ----------------------------------------------------------------------------
CREATE TABLE "التقييم" (
    rating_id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    visit_id              UUID NOT NULL UNIQUE REFERENCES "الزيارات"(visit_id) ON DELETE CASCADE,
    "التقييم_اجمالي"      SMALLINT NOT NULL CHECK ("التقييم_اجمالي" BETWEEN 1 AND 5),
    "ملاحظات"             TEXT,
    "تم_التقييم_بواسطة"   UUID NOT NULL REFERENCES "المستخدمون"(user_id),
    "تاريخ_التقييم"       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ----------------------------------------------------------------------------
-- سجل التدقيق (اختياري للـ MVP، موصى به لبيئة الإنتاج)
-- ----------------------------------------------------------------------------
CREATE TABLE "سجل_التدقيق" (
    log_id        BIGSERIAL PRIMARY KEY,
    user_id       UUID REFERENCES "المستخدمون"(user_id),
    "الجدول"      VARCHAR(50) NOT NULL,
    "معرف_السجل"  UUID NOT NULL,
    "الإجراء"     VARCHAR(20) NOT NULL, -- إنشاء / تعديل / حذف
    "التفاصيل"    JSONB,
    "الوقت"       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- جدول تعيين اختياري: عربي → إنجليزي (لفرق تفضل معرّفات إنجليزية في الكود)
-- ============================================================================
-- المستخدمون          -> users
-- المندوبون           -> reps
-- العملاء             -> clients
-- الزيارات            -> visits
-- التقييم             -> ratings
-- الاسم               -> name
-- العنوان             -> address
-- المنطقة             -> region
-- خط_العرض/الطول      -> latitude / longitude
-- تاريخ_الزيارة       -> visit_date
-- وقت_البداية/النهاية -> start_time / end_time
-- مدة_الزيارة         -> duration_minutes
-- نوع_الزيارة         -> visit_type
-- التقييم_اجمالي      -> overall_rating
