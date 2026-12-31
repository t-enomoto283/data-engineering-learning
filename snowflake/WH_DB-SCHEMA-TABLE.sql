-- WAREHOUSEの設定を確認
SHOW WAREHOUSE;
/*上記によると、3つのWAREHOUSEが存在した。
  WAREHOUSE名                     サイズ     稼働状態     自動停止
  COMPUTE_WH                      X-Small   SUSPENDED   300秒
  SNOWFLAKE_LEARNING_WH           X-Small   SUSPENDED   300秒
  SYSTEM$STREAMLIT_NOTEBOOK_WH    X-Small   SUSPENDED   60秒
すべて自動起動（auto_resume = true）が有効です。
現在使用するWAREHOUSEは COMPUTE_WH です。*/

-- 無料利用枠の節約設定
ALTER WAREHOUSE COMPUTE_WH
SET AUTO_SUSPEND = 60;
/*今回は個人学習であり、操作の合間に時間が空くため、自動停止を300秒から60秒に変更
AUTO_SUSPEND は秒単位で設定します。WAREHOUSEの起動ごとに最低60秒分の計算リソース利用が計上されます。*/


-- Snowflakeの基本構造
/*
  役割              BigQuery           Snowflake
  管理単位           Project            Account（概念上の違いあり）
  データの格納・分類   Dataset            Database・Schema
  データの実体        Table              Table
  SQLの計算リソース   BigQueryの計算基盤   Virtual Warehouse

Snowflakeのデータ格納構造は以下のようになります。WAREHOUSEはデータの格納先ではありません。
Account
 ├─ Database
 │   └─ Schema
 │       ├─ Table
 │       └─ View
 │
 └─ Virtual Warehouse（計算リソース）
*/


-- 現在使用している権限、計算リソース、データベース、スキーマを確認するための関数
SELECT
  CURRENT_ROLE(),
  CURRENT_WAREHOUSE(),
  CURRENT_DATABASE(),
  CURRENT_SCHEMA();

-- データベース作成
CREATE DATABASE IF NOT EXISTS SNOWFLAKE_TRAINING;

-- 学習用スキーマを作成
CREATE SCHEMA IF NOT EXISTS SNOWFLAKE_TRAINING.SALES_ANALYSIS;

/*
Snowflakeでは、通常のデータベースやテーブルの作成は、
最高管理者権限のACCOUNTADMINではなくSYSADMINなどの適切なロールを使用することが推奨。
画面上部の ACCOUNTADMIN をクリックし、SYSADMIN に変更。
*/

-- 使用するデータベース・スキーマの指定
-- これにより、以降はテーブル名だけで対象テーブルを指定できるようになります。
USE DATABASE SNOWFLAKE_TRAINING;
USE SCHEMA SALES_ANALYSIS;

-- 現在の設定を確認
SELECT
  CURRENT_ROLE(),
  CURRENT_WAREHOUSE(),
  CURRENT_DATABASE(),
  CURRENT_SCHEMA();



-- テーブル作成
/*テーブル名：PURCHASE_DETAILS
1レコードの粒度：1購買明細（レシート内の1商品明細）*/
CREATE TABLE IF NOT EXISTS PURCHASE_DETAILS(
  detail_id INTEGER NOT NULL,
  transaction_id VARCHAR(20) NOT NULL,
  purchase_date DATE NOT NULL,
  store_id VARCHAR(10) NOT NULL,
  customer_id VARCHAR(10),
  product_id VARCHAR(10) NOT NULL,
  quantity INTEGER NOT NULL,
  unit_price INTEGER NOT NULL
);

-- テーブル定義の確認
DESCRIBE TABLE PURCHASE_DETAILS;



-- CSVデータの取り込み
/*
Snowflakeでは、ステージにCSVを配置し、COPY INTO を使って既存テーブルにデータを取り込む方法があります。
これは今回覚えておきたいSnowflakeにおけるデータ取り込みの仕組みです。
  ローカルのCSVファイル
    ↓
  STAGE（ステージ）：ファイルの格納場所
    ↓
  COPY INTO による取り込み
    ↓
  PURCHASE_DETAILS：購買明細テーブル
*/

-- 内部ステージの作成。まず、以下のSQLを実行
CREATE STAGE IF NOT EXISTS SALES_STAGE;

-- 続いて、作成されたことを確認
SHOW STAGES;

/*
  SQL文           役割
  CREATE STAGE   ファイルの格納場所を作成
  SHOW STAGES    ステージの一覧を確認
今回はSnowflakeが管理する内部ステージを使用するため、別途AWSなどの契約は不要
*/

-- ステージへのCSVアップロード
/*
次は、ダウンロードしたCSVをステージに格納します。
  1. Snowflakeの左側メニューから Ingestion を選択
  2. Add Data を選択
  3. Load files into a Stage を選択
  4. purchase_details.csv を指定
  5. 以下の格納先を指定
    項目       選択する値
    Database  SNOWFLAKE_TRAINING
    Schema    SALES_ANALYSIS
    Stage     SALES_STAGE
  6.下部の入力欄は、ステージ内のフォルダ（格納先パス）を指定するためのものです。
  今回はフォルダ分けする必要がないため、空欄のままで問題なし
    空欄の場合：SALES_STAGEの直下に格納
    入力した場合：指定したフォルダ内に格納
  7. Upload を押下

アップロードが完了したら、次のSQLで確認します。
LIST は、ステージ内に格納されているファイルを確認するコマンドです。@ はステージを参照する際に使用します。
この段階では、まだPURCHASE_DETAILSテーブルにデータは入っていません。
*/
LIST @SALES_STAGE;

-- COPY INTOによるデータ取り込み
/*次は、ステージ内のCSVから、作成済みのテーブルへデータを取り込みます。*/
COPY INTO PURCHASE_DETAILS
FROM @SALES_STAGE/purchase_details.csv
FILE_FORMAT = (
  TYPE = CSV
  FIELD_DELIMITER = ','
  SKIP_HEADER = 1
  DATE_FORMAT = 'YYYY-MM-DD'
  EMPTY_FIELD_AS_NULL = TRUE
)
ON_ERROR = 'ABORT_STATEMENT';

/*各設定の意味
今回はファイル形式の設定をSQL文内に直接記述しています
  記述                   意味
  COPY INTO             取り込み先のテーブルを指定
  FROM                  取り込み元のファイルを指定
  TYPE                  ファイル形式
  FIELD_DELIMITER       カラムの区切り文字
  SKIP_HEADER           ヘッダー行を1行除外
  DATE_FORMAT           日付の形式
  EMPTY_FIELD_AS_NULL   空欄をNULLとして取り込む
  ON_ERROR              エラー発生時に取り込みを中止
*/

-- 取り込み後の確認
SELECT
  COUNT(*)
FROM PURCHASE_DETAILS;

SELECT
  *
FROM PURCHASE_DETAILS
ORDER BY
  detail_id;



/*
店舗別・月別の売上集計
PURCHASE_DETAILS を使用し、店舗別・月別に以下を集計してください。
  出力カラム          内容
  purchase_month     購買月（月初日）
  store_id           店舗ID
  total_sales        売上金額
  transaction_count  取引数
  customer_count     ユニーク会員数
集計条件
  売上金額は購入数量×商品単価
  取引数はレシート番号を重複なくカウント
  会員数には非会員を含めない
  購買月、店舗IDの昇順
*/
SELECT
  DATE_TRUNC('month', purchase_date) AS purchase_month,
  store_id,
  SUM(quantity * unit_price) AS total_sales,
  COUNT(DISTINCT transaction_id) AS transaction_count,
  COUNT(DISTINCT customer_id) AS customer_count
FROM PURCHASE_DETAILS
GROUP BY
  DATE_TRUNC('month', purchase_date),
  store_id
ORDER BY
  purchase_month ASC,
  store_id ASC;


/*
先ほどの店舗別・月別売上集計を利用し、各月で最も売上金額が多い店舗を抽出してください。
出力要件
  カラム名            内容
  purchase_month     購買月
  store_id           店舗ID
  total_sales        月間売上金額
  transaction_count  取引数
  customer_count     ユニーク会員数
集計条件
  QUALIFY と ROW_NUMBER() を使用
  売上金額が同額の場合は店舗IDの昇順で優先
  購買月の昇順で出力
*/
SELECT
  DATE_TRUNC('month', purchase_date) AS purchase_month,
  store_id,
  SUM(quantity * unit_price) AS total_sales,
  COUNT(DISTINCT transaction_id) AS transaction_count,
  COUNT(DISTINCT customer_id) AS customer_count
FROM PURCHASE_DETAILS
GROUP BY
  DATE_TRUNC('month', purchase_date),
  store_id
QUALIFY ROW_NUMBER() OVER (
  PARTITION BY DATE_TRUNC('month', purchase_date)
  ORDER BY SUM(quantity * unit_price) DESC, store_id ASC
) = 1
ORDER BY
  purchase_month ASC;


