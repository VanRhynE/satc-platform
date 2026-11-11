-- SATC transactional schema (RDS PostgreSQL). Idempotent: safe to run on every start.
CREATE TABLE IF NOT EXISTS centres (
  centre_id   VARCHAR(10) PRIMARY KEY,
  name        VARCHAR(100) NOT NULL,
  country     CHAR(2)      NOT NULL,
  created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS artisans (
  artisan_id     SERIAL PRIMARY KEY,
  centre_id      VARCHAR(10)  NOT NULL REFERENCES centres(centre_id),
  full_name      VARCHAR(120) NOT NULL,
  craft          VARCHAR(40)  NOT NULL,
  payout_method  VARCHAR(20)  NOT NULL DEFAULT 'mobile_money',
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS customers (
  customer_id  SERIAL PRIMARY KEY,
  email        VARCHAR(254) NOT NULL UNIQUE,
  cognito_sub  VARCHAR(64)  UNIQUE,
  country      CHAR(2),
  created_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS orders (
  order_id        UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id     INT          NOT NULL REFERENCES customers(customer_id),
  status          VARCHAR(20)  NOT NULL DEFAULT 'PLACED'
                  CHECK (status IN ('PLACED','PAID','PACKED','SHIPPED','DELIVERED','CANCELLED')),
  currency        CHAR(3)      NOT NULL DEFAULT 'USD',
  subtotal        NUMERIC(12,2) NOT NULL,
  commission      NUMERIC(12,2) NOT NULL,
  artisan_payout  NUMERIC(12,2) NOT NULL,
  created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS order_items (
  order_id    UUID         NOT NULL REFERENCES orders(order_id) ON DELETE CASCADE,
  line_no     SMALLINT     NOT NULL,
  product_id  VARCHAR(40)  NOT NULL,
  artisan_id  INT          REFERENCES artisans(artisan_id),
  qty         SMALLINT     NOT NULL CHECK (qty > 0),
  unit_price  NUMERIC(10,2) NOT NULL CHECK (unit_price > 0),
  PRIMARY KEY (order_id, line_no)
);

CREATE TABLE IF NOT EXISTS payments (
  payment_id    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id      UUID        NOT NULL REFERENCES orders(order_id),
  provider      VARCHAR(20) NOT NULL CHECK (provider IN ('stripe','mobile_money')),
  provider_ref  VARCHAR(100) NOT NULL,          -- token only; card data is never stored (PCI-DSS SAQ A)
  status        VARCHAR(20) NOT NULL DEFAULT 'PENDING',
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indexing strategy: support the three hottest queries
CREATE INDEX IF NOT EXISTS idx_orders_customer_created ON orders (customer_id, created_at DESC); -- "my orders"
CREATE INDEX IF NOT EXISTS idx_orders_status          ON orders (status) WHERE status <> 'DELIVERED'; -- fulfilment queue (partial)
CREATE INDEX IF NOT EXISTS idx_order_items_artisan     ON order_items (artisan_id);               -- artisan earnings
CREATE INDEX IF NOT EXISTS idx_artisans_centre         ON artisans (centre_id);
CREATE INDEX IF NOT EXISTS idx_payments_order          ON payments (order_id);

-- Reference data: the 8 production centres
INSERT INTO centres (centre_id, name, country) VALUES
  ('BW-GAB', 'Gaborone Pottery Centre', 'BW'),
  ('BW-MAU', 'Maun Basketry & Leather', 'BW'),
  ('ZA-JHB', 'Johannesburg Textiles', 'ZA'),
  ('ZA-DBN', 'Durban Beadwork & Jewellery', 'ZA'),
  ('ZW-HRE', 'Harare Stone & Wood Carving', 'ZW'),
  ('ZW-BUL', 'Bulawayo Textiles', 'ZW'),
  ('NA-WDH', 'Windhoek Leather & Skincare', 'NA'),
  ('NA-SWA', 'Swakopmund Jewellery', 'NA')
ON CONFLICT (centre_id) DO NOTHING;
