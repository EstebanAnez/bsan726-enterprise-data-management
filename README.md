# Enterprise Data Management: SQL, Warehousing, Spark and Graphs

Code and writing from **BSAN 726, Enterprise Data Management** (University of Kansas, Fall 2026), part of my MBA/MSBA. The common thread across every folder is the same engineering habit: **a query that runs is not proof that it is right**, so every result here is checked against a source total, a row count or the schema itself.

![Star schema for the sales warehouse](blog/images/d3_star_schema.png)

## Read the series

| Part | Post | What it shows |
|---|---|---|
| 1 | [The Query Ran. The Answer Was Wrong.](blog/01-the-query-ran-the-answer-was-wrong.md) | Data quality audit in SQL; a GenAI join that double counted **$5,400** and how reconciliation caught it |
| 2 | [From Transactions to a Star Schema](blog/02-from-transactions-to-a-star-schema.md) | OLTP to star schema ETL in Oracle with identity surrogate keys; row, total and key reconciliation; a **$33,582.50** regional difference explained to the dollar |
| 3 | [Schema on Read: Why Spark Thought Huawei Outsold Walmart](blog/03-schema-on-read-why-spark-thought-huawei-outsold-walmart.md) | Hadoop and Spark concepts; exploring 155,465 FAA wildlife strike reports; a text sort bug fixed with a cast |
| 4 | [One Pattern Instead of Four Joins](blog/04-one-pattern-instead-of-four-joins.md) | Neo4j property graph of 54,928 trade flows; Cypher versus SQL; a misspelled property that returned 0 instead of an error |

Published versions: **Medium:** [Part 1](https://medium.com/@estebana.velarde/the-query-ran-the-answer-was-wrong-d2d0d0e157dc) · [Part 2](https://medium.com/@estebana.velarde/from-transactions-to-a-star-schema-771f4e87a8cd) · [Part 3](https://medium.com/@estebana.velarde/schema-on-read-why-spark-thought-huawei-outsold-walmart-b5d0588e32c0) · [Part 4](https://medium.com/@estebana.velarde/one-pattern-instead-of-four-joins-a5a2e712204b) · **Portfolio:** [estebananez.github.io](https://estebananez.github.io/Esteban-Anez---Portfolio-Website/writing.html)

## What is in this repository

```
sql/
  01_data_quality_audit.sql        profiling queries, fan out diagnosis and fix, business rule checks
  02_sales_warehouse_etl.sql       dimensions, staging, fact load, foreign keys, reconciliation
cypher/
  trade_network.cypher             load, validation, analytical patterns, the silent zero bug
spark/
  spark_sql_faa_and_schema_on_read.ipynb   Colab notebook: DataFrames, temp views, Spark SQL, casting
blog/
  01 to 04 *.md                    the four posts, with diagrams and result screenshots in blog/images
```

## Highlights

* **Reconciliation as a habit.** Every aggregate is tied back to a trusted total. That is how a confident looking manager report turned out to be $5,400 too high, and how a warehouse discrepancy was traced to two unstandardized `REGION` values.
* **Dimensional modeling from scratch.** Grain declared first, identity surrogate keys, a degenerate dimension for the order number, a staging table to swap business keys for surrogate keys, and foreign keys added after the load.
* **Schema awareness across engines.** Oracle enforces types on write, Spark interprets them on read, and Neo4j has no fixed schema at all. Each one produced a different silent failure, and each fix started by checking what the data actually contains (`'[' || col || ']'`, `printSchema()`, `CALL db.propertyKeys()`).
* **Reviewing GenAI code.** Three of the bugs in this repository came from AI generated queries that ran without errors. The fixes and the checks that exposed them are documented next to the code.

**Tools:** Oracle SQL (SQL Developer Web), window functions and CTEs, star schema design, Apache Spark and Spark SQL (PySpark in Google Colab), Neo4j and Cypher, draw.io.

## How to run

* **SQL:** Oracle Autonomous Database or Oracle Live SQL. The scripts expect the five `PUR_*` source tables from a practice schema used in the course; that source data belongs to the course and is not included.
* **Cypher:** a blank Neo4j Sandbox or AuraDB Free instance. The load statements pull public CSV files directly from GitHub.
* **Spark:** open the notebook in Google Colab and upload the two public CSV files listed at the top of the notebook.

## Data sources

* FAA National Wildlife Strike Database: https://wildlife.faa.gov/home
* International trade 2017, Observatory of Economic Complexity (CSV mirror): https://github.com/KarAnalytics/InternationalTrade2017
* Fortune Global 500, 2024 (CSV): https://github.com/KarAnalytics/datasets

No assignment questions, exam material or non public data are included in this repository.

## About me

I am Esteban Añez Velarde, an MBA/MSBA student at the University of Kansas with undergraduate degrees in Finance and Business Analytics. I build data tools, AI agents and stablecoin apps for finance.

[Portfolio](https://estebananez.github.io/Esteban-Anez---Portfolio-Website/) · [LinkedIn](https://www.linkedin.com/in/esteban-anez) · [GitHub](https://github.com/EstebanAnez)

Course: BSAN 726, taught by Dr. Karthik Srinivasan, KU School of Business.
