---
title: "From Transactions to a Star Schema"
subtitle: "Building a small sales warehouse in Oracle, and proving it matches the source"
series: "Notes from Enterprise Data Management, part 2 of 4"
author: "Esteban Añez Velarde"
date: "December 2026"
---

# From Transactions to a Star Schema

*Building a small sales warehouse in Oracle, and proving it matches the source.*

*Part 2 of 4 in my series on what I learned in BSAN 726, Enterprise Data Management.*

In [part 1](01-the-query-ran-the-answer-was-wrong.md) I audited a small retail database with SQL and found inconsistent region labels, a join that double counted sales, and prices below cost. In this post I use that same database as the source for a data warehouse. The goal was not a huge system. It was to go through every step a data engineer goes through, by hand, so the concepts behind drag and drop ETL tools stop being magic.

## Two jobs, two designs

The source database is an **OLTP** system (online transaction processing). It records each sale as it happens, so it is designed for fast inserts and updates and it is **normalized**: customers, products and sales live in separate tables so that each fact is stored once. If a customer moves, you update one row.

A warehouse serves a different job, **OLAP** (online analytical processing). Managers want questions like "revenue by region by quarter" answered quickly over years of history. For that, a **dimensional model** works better: one tall, thin **fact table** of measurable events, surrounded by short, wide **dimension tables** that describe them. Drawn out, it looks like a star.

| | OLTP database | OLAP warehouse |
|---|---|---|
| Purpose | Run the business | Analyze the business |
| Typical query | One record at a time | Aggregates over many rows |
| Design | Normalized entities and relationships | Facts and dimensions (star schema) |
| Data | Current | Current and historical |
| Users | Operational staff and applications | Analysts and managers |

We discussed two schools of thought: Bill Inmon's enterprise warehouse in third normal form feeding data marts, and Ralph Kimball's warehouse built from dimensional data marts. For a single business process like sales, Kimball's star schema is the natural fit, so that is what I built.

## Step 1: design before code

Kimball's method starts with four decisions, and writing them in one sentence each kept me honest:

* **Business process:** product sales.
* **Grain:** one row per sale line, meaning one product bought by one customer on one date within one order. This matches one row of the source sales table.
* **Facts:** unit price, quantity and total amount.
* **Dimensions:** customer, product and date. The order number stays in the fact table as a **degenerate dimension**, a key with no attributes of its own that still lets you group lines into baskets.

![Star schema: FACT_SALES in the middle, with DIM_CUSTOMER, DIM_PRODUCT and DIM_DATE around it](images/d3_star_schema.png)

Declaring the grain first matters more than it sounds. If the grain is fuzzy, someone eventually joins a table at a different level of detail and you get the fan out problem from part 1, inside your warehouse.

## Step 2: dimensions with surrogate keys

Every dimension gets a **surrogate key**: a meaningless integer the warehouse generates, separate from the business key that came from the source. Oracle can generate it for you with an identity column.

Why not just reuse `CUSTOMER_ID`? Business keys can change, can collide when you merge two source systems, and cannot track history. If a customer moves from Kansas to Virginia and you want old sales to stay in Kansas, you add a second customer row with a new surrogate key (a type 2 slowly changing dimension). That is impossible if the business key is the primary key.

The load is also where the cleaning from part 1 finally becomes permanent. I combined first and last name into one column and standardized the region on the way in:

```sql
CREATE TABLE DIM_CUSTOMER (
    CUSTOMER_SK   NUMBER GENERATED ALWAYS AS IDENTITY,
    CUSTOMER_ID   NUMBER NOT NULL,
    CUSTOMER_NAME VARCHAR2(101),
    ADDRESS       VARCHAR2(80),
    CITY          VARCHAR2(40),
    COUNTRY       VARCHAR2(50),
    DATE_ADDED    DATE,
    REGION        VARCHAR2(10),
    EMAIL         VARCHAR2(100),
    CONSTRAINT DIM_CUSTOMER_PK PRIMARY KEY (CUSTOMER_SK),
    CONSTRAINT DIM_CUSTOMER_NK UNIQUE (CUSTOMER_ID)
);

INSERT INTO DIM_CUSTOMER
    (CUSTOMER_ID, CUSTOMER_NAME, ADDRESS, CITY, COUNTRY, DATE_ADDED, REGION, EMAIL)
SELECT CUSTOMER_ID,
       TRIM(FIRST_NAME || ' ' || LAST_NAME),
       ADDRESS, CITY, COUNTRY, DATE_ADDED,
       UPPER(TRIM(REGION)),
       EMAIL
FROM PUR_CUSTOMER;
```

The unique constraint on `CUSTOMER_ID` is a small guard I added: it guarantees the business key maps to exactly one current row, which the fact load depends on.

The date dimension is built from the distinct sales dates, with the calendar attributes analysts actually filter on:

```sql
INSERT INTO DIM_DATE (SALES_DATE, DAY_OF_WEEK, MONTH_NAME, QUARTER_NAME, SALES_YEAR)
SELECT DISTINCT
       TRUNC(SALES_DATE),
       TRIM(TO_CHAR(SALES_DATE, 'DAY',   'NLS_DATE_LANGUAGE=ENGLISH')),
       TRIM(TO_CHAR(SALES_DATE, 'MONTH', 'NLS_DATE_LANGUAGE=ENGLISH')),
       'Q' || TO_CHAR(SALES_DATE, 'Q'),
       EXTRACT(YEAR FROM SALES_DATE)
FROM PUR_SALES
WHERE SALES_DATE IS NOT NULL;
```

`TRUNC` is there on purpose. Oracle `DATE` values carry a time, and two sales on the same day at different times would otherwise create two rows for one date and break the join later. That gave me 24 customers, 15 products and 63 distinct dates.

![Row counts: DIM_CUSTOMER 24, DIM_PRODUCT 15, DIM_DATE 63](images/p2_dimension_counts.png)

## Step 3: swap business keys for surrogate keys

The fact table is built in two moves. First a temporary, denormalized staging table holds the sales with their original business keys and the derived quantity:

```sql
CREATE TABLE TEMP_SALES_FACT AS
SELECT SALES_ID, ORDER_ID, PRODUCT_ID, CUSTOMER_ID,
       TRUNC(SALES_DATE) AS SALES_DATE,
       UNIT_PRICE,
       ROUND(TOTAL_AMOUNT / NULLIF(UNIT_PRICE, 0), 2) AS QUANTITY,
       TOTAL_AMOUNT
FROM PUR_SALES;
```

![Staging rows, including the fractional quantities from part 1](images/p2_temp_fact.png)

Then each business key is looked up in its dimension and replaced by the surrogate key:

```sql
INSERT INTO FACT_SALES
    (CUSTOMER_SK, PRODUCT_SK, DATE_SK, ORDER_ID, UNIT_PRICE, QUANTITY, TOTAL_AMOUNT)
SELECT dc.CUSTOMER_SK, dp.PRODUCT_SK, dd.DATE_SK,
       tsf.ORDER_ID, tsf.UNIT_PRICE, tsf.QUANTITY, tsf.TOTAL_AMOUNT
FROM TEMP_SALES_FACT tsf
JOIN DIM_CUSTOMER dc ON tsf.CUSTOMER_ID = dc.CUSTOMER_ID
JOIN DIM_PRODUCT  dp ON tsf.PRODUCT_ID  = dp.PRODUCT_ID
JOIN DIM_DATE     dd ON tsf.SALES_DATE  = dd.SALES_DATE;
```

Finally, foreign keys from the fact table to each dimension are added with `ALTER TABLE`, so the database itself refuses any fact that points to a customer, product or date that does not exist. That is referential integrity doing quiet work in the background.

Notice that the staging table carried the fractional quantities from part 1 straight into the warehouse. A warehouse does not fix bad source data by itself. It faithfully preserves whatever you load, which is why the audit has to happen first.

![The ETL flow I followed, from source tables to the star schema](images/d4_etl_flow.png)

## Step 4: reconcile, or it did not happen

This is the step I now consider the most important, and the one most tutorials skip. A warehouse is only useful if people trust that it tells the same story as the source. I checked three things.

**Same number of rows.** `FACT_SALES` and `PUR_SALES` both have 103 rows, so no sale was lost by an inner join and none was duplicated.

**Same total.** Both sum to $138,549.50.

```sql
SELECT 'PUR_SALES' AS TABLE_NAME, ROUND(SUM(TOTAL_AMOUNT), 2) AS TOTAL_AMOUNT
FROM PUR_SALES
UNION ALL
SELECT 'FACT_SALES', ROUND(SUM(TOTAL_AMOUNT), 2)
FROM FACT_SALES;
```

![Both totals are 138,549.50](images/p2_total_reconcile.png)

**No orphaned facts.** Zero rows with a missing surrogate key.

![Zero fact rows with a missing surrogate key](images/p2_missing_keys.png)

Then came the interesting one. I computed MIDWEST revenue twice: once from the source with the plain filter `REGION = 'MIDWEST'`, and once from the warehouse.

```sql
SELECT 'SOURCE' AS DATA_SOURCE, ROUND(SUM(s.TOTAL_AMOUNT), 2) AS MIDWEST_REVENUE
FROM PUR_SALES s
JOIN PUR_CUSTOMER c ON s.CUSTOMER_ID = c.CUSTOMER_ID
WHERE c.REGION = 'MIDWEST'
UNION ALL
SELECT 'WAREHOUSE', ROUND(SUM(fs.TOTAL_AMOUNT), 2)
FROM FACT_SALES fs
JOIN DIM_CUSTOMER dc ON fs.CUSTOMER_SK = dc.CUSTOMER_SK
WHERE dc.REGION = 'MIDWEST';
```

![Source 17,172.50 versus warehouse 50,755](images/p2_midwest_source_vs_warehouse.png)

The source said $17,172.50. The warehouse said $50,755.00. A difference of $33,582.50 looks alarming until you remember part 1: two Midwest customers were stored as `' MIDWEST'` and `'Midwest'`, and one of them is among the company's biggest buyers. The source query silently dropped them. The warehouse, which standardized the region during the load, counted them. **The overall totals match and the regional totals differ, which is exactly what a successful cleaning step should produce.** Being able to explain a difference to the dollar is what turns "the numbers don't match" into "here is why the warehouse is more correct."

## How this connects to our group project

My team applied the same thinking to the FAA National Wildlife Strike Database, a public dataset of bird and wildlife collisions with aircraft. We designed a normalized Oracle database for the records and a proposed star schema around a strike fact table for analysis. Our biggest design lesson came from the date: our first model stored incident time inside the date entity, which broke the moment two strikes happened on the same day at different times. Time moved to the strike record and the date dimension stayed one row per day, the same reason I used `TRUNC` above.

## Takeaways

* Write the grain in one sentence before writing any SQL.
* Use surrogate keys so the warehouse can survive changing business keys and keep history.
* Clean during the load, but audit before it, because the warehouse preserves whatever you give it.
* Reconcile row counts, totals and missing keys every time, and be able to explain every difference.

In **part 3** I leave Oracle for Spark, where the database no longer checks your data types for you, and a column of revenue figures made Huawei look bigger than Walmart.

---

*References for this post are collected at the end of part 4.*
