USE DATABASE SNOWFLAKE_TRAINING;
USE SCHEMA SALES_ANALYSIS;

-- 会員マスタの作成
/*
テーブル名：CUSTOMER_MASTER
レコード粒度：1会員につき1レコード
結合関係
  テーブル           結合キー       レコード粒度
  CUSTOMER_MASTER   customer_id  会員単位
  PURCHASE_DETAILS  customer_id  購買明細単位
結合関係は1対多（1:N）を想定
*/
CREATE TABLE IF NOT EXISTS CUSTOMER_MASTER (
    customer_id VARCHAR(10) NOT NULL,
    registration_date DATE NOT NULL,
    birth_date DATE,
    gender VARCHAR(10),
    home_area VARCHAR(20)
);

DESCRIBE TABLE CUSTOMER_MASTER;


-- INSERTによる会員データ登録
/*
今回はCSVを取り込むのではなく、SQLを用いて直接データを登録
Snowflakeでは、1つのINSERT文で複数レコードを登録できます。
今回の架空データには、意図的に以下のケースを含めています。
  C006：一部の会員属性が未登録
  C007：会員登録済みだが購買履歴がない
*/
INSERT INTO CUSTOMER_MASTER(
  customer_id,
  registration_date,
  birth_date,
  gender,
  home_area
)
VALUES
  ('C001', '2026-06-10', '1990-04-15', 'M', '東京'),
  ('C002', '2026-07-05', '1985-09-20', 'F', '神奈川'),
  ('C003', '2026-07-10', '2000-02-10', 'F', '東京'),
  ('C004', '2026-08-01', '1995-11-08', 'M', '神奈川'),
  ('C005', '2026-09-01', '1978-06-12', 'F', '埼玉'),
  ('C006', '2026-09-07', NULL, NULL, '東京'),
  ('C007', '2026-09-20', '2002-03-25', 'M', '千葉')
;


-- テーブル STORE_MASTER と PRODUCT_MASTERの作成
/*
STORE_MASTER（店舗マスタ）
レコード粒度：1店舗につき1レコード
*/
CREATE TABLE IF NOT EXISTS STORE_MASTER(
  store_id VARCHAR(10) NOT NULL,
  store_name VARCHAR(50) NOT NULL,
  store_area VARCHAR(20) NOT NULL,
  open_date DATE NOT NULL
);

INSERT INTO STORE_MASTER(
  store_id,
  store_name,
  store_area,
  open_date
)
VALUES
  ('S001', '新宿店', '東京', '2020-04-01'),
  ('S002', '横浜店', '神奈川', '2021-06-01'),
  ('S003', '大宮店', '埼玉', '2023-09-01')
;


/*
PRODUCT_MASTER（商品マスタ）
レコード粒度：1商品につき1レコード
standard_priceはマスタ上の標準販売単価。
実際の売上集計には、購買時点の単価である PURCHASE_DETAILS.unit_price を使用する想定。
*/
CREATE TABLE IF NOT EXISTS PRODUCT_MASTER(
  product_id VARCHAR(10) NOT NULL,
  product_name VARCHAR(50) NOT NULL,
  category VARCHAR(20) NOT NULL,
  standard_price INTEGER NOT NULL
);

INSERT INTO PRODUCT_MASTER(
  product_id,
  product_name,
  category,
  standard_price
)
VALUES
  ('P001', 'ハンバーグ定食', 'メイン', 800),
  ('P002', 'ステーキ定食', 'メイン', 950),
  ('P003', 'ソフトドリンク', 'ドリンク', 200),
  ('P004', 'サラダセット', 'サイド', 700)
;



-- 会員別の購買実績分析
/*
業務背景：
  販促施策の検討に向けて、登録会員ごとの購買実績を把握したい。
使用データ：
  CUSTOMER_MASTER
  PURCHASE_DETAILS
業務要件
  対象期間：2026年7月～9月
  購買実績のない会員も出力する
  購買実績のない会員の売上金額・取引数は0、初回・最終購買日はNULLとする
  初回・最終購買日は対象期間内の購買実績から算出する
  非会員の購買実績は集計対象外とする
出力要件：
  カラム名               内容
  customer_id           会員ID
  home_area             居住エリア
  registration_date     会員登録日
  first_purchase_date   対象期間内の初回購買日
  last_purchase_date    対象期間内の最終購買日
  transaction_count     取引数（レシート番号を重複なくカウント）
  total_sales           購買金額の合計
並び順：customer_idの昇順
*/
SELECT DISTINCT
  c.customer_id,
  c.home_area,
  c.registration_date,
  FIRST_VALUE(p.purchase_date) OVER (
    PARTITION BY c.customer_id
    ORDER BY p.purchase_date ASC
    ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
  ) AS first_purchase_date,
  LAST_VALUE(p.purchase_date) OVER (
    PARTITION BY c.customer_id
    ORDER BY p.purchase_date ASC
    ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
  ) AS last_purchase_date,
  COUNT(DISTINCT p.transaction_id) OVER (
    PARTITION BY c.customer_id
  ) AS transaction_count,
  IFNULL(
    SUM(p.quantity * p.unit_price) OVER (
      PARTITION BY c.customer_id
    ),
    0
  ) AS total_sales
FROM CUSTOMER_MASTER c
LEFT OUTER JOIN PURCHASE_DETAILS p
  ON c.customer_id = p.customer_id
  AND p.purchase_date >= DATE '2026-07-01' AND p.purchase_date < DATE '2026-10-01'
ORDER BY
  c.customer_id ASC;

/*または*/
SELECT
  c.customer_id,
  c.home_area,
  c.registration_date,
  MIN(p.purchase_date) AS first_purchase_date,
  MAX(p.purchase_date) AS last_purchase_date,
  COUNT(DISTINCT p.transaction_id) AS transaction_count,
  IFNULL(SUM(p.quantity * p.unit_price), 0) AS total_sales
FROM CUSTOMER_MASTER c
LEFT OUTER JOIN PURCHASE_DETAILS p
  ON c.customer_id = p.customer_id
  AND p.purchase_date >= DATE '2026-07-01' AND p.purchase_date < DATE '2026-10-01'
GROUP BY
  c.customer_id,
  c.home_area,
  c.registration_date
ORDER BY
  c.customer_id ASC;


-- 店舗別・商品カテゴリ別の売上構成比分析
/*
業務背景：
  店舗ごとに売上を支えている商品カテゴリの違いを把握し、販促施策の検討材料にしたい。
使用データ
  PURCHASE_DETAILS
  STORE_MASTER
  PRODUCT_MASTER
業務要件
  購買対象期間：2026年7月1日～9月30日
  会員・非会員ともに集計対象
  店舗別・商品カテゴリ別に売上金額を集計
  店舗全体の売上に占める各カテゴリの売上構成比を算出
  購買実績のない店舗・カテゴリの組み合わせは出力不要
出力要件
  カラム名            内容
  store_id           店舗ID
  store_name         店舗名
  category           商品カテゴリ
  category_sales     カテゴリ別売上金額
  store_total_sales  店舗全体の売上金額
  sales_ratio        売上構成比（％、小数第2位まで）
並び順：
  店舗IDの昇順
  カテゴリ別売上金額の降順
  商品カテゴリの昇順
*/
WITH t1 AS (
  SELECT DISTINCT
    s.store_id,
    s.store_name,
    p.category,
    SUM(d.quantity * d.unit_price) OVER (
      PARTITION BY s.store_id, p.category
    ) AS category_sales,
    SUM(d.quantity * d.unit_price) OVER (
      PARTITION BY s.store_id
    ) AS store_total_sales
  FROM PURCHASE_DETAILS d
  INNER JOIN STORE_MASTER s
    ON d.store_id = s.store_id
  INNER JOIN PRODUCT_MASTER p
    ON d.product_id = p.product_id
  WHERE
    d.purchase_date BETWEEN DATE '2026-07-01' AND DATE '2026-09-30'
)
SELECT
  store_id,
  store_name,
  category,
  category_sales,
  store_total_sales,
  ROUND(
    category_sales / NULLIF(store_total_sales, 0) * 100,
    2
  ) AS sales_ratio
FROM t1
ORDER BY
  store_id ASC,
  category_sales DESC,
  category ASC;





