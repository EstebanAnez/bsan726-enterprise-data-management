---
title: "Schema on Read: Why Spark Thought Huawei Outsold Walmart"
subtitle: "From Hadoop to Spark SQL in Colab, and the data type check nobody runs for you"
series: "Notes from Enterprise Data Management, part 3 of 4"
author: "Esteban Añez Velarde"
date: "December 2026"
---

# Schema on Read: Why Spark Thought Huawei Outsold Walmart

*From Hadoop to Spark SQL in Colab, and the data type check nobody runs for you.*

*Part 3 of 4 in my series on what I learned in BSAN 726, Enterprise Data Management.*

In parts [1](01-the-query-ran-the-answer-was-wrong.md) and [2](02-from-transactions-to-a-star-schema.md) everything lived in Oracle, a database that enforces types and keys before data is even allowed in. This post is about leaving that safety net for Spark, where you can query a raw CSV in seconds, and where a column of revenue numbers can quietly turn into a column of text.

## Why Hadoop existed in the first place

When data outgrows one machine, you have two choices: buy a bigger machine (vertical scaling, which gets expensive fast) or spread the work across many ordinary machines (horizontal scaling). Hadoop made the second option practical. Three pieces do the work:

* **HDFS**, the Hadoop Distributed File System, splits each file into large blocks (typically 128 MB) and stores copies of every block on several machines. A **NameNode** keeps the map of which blocks live where, and **DataNodes** hold the blocks. If a disk dies, another copy takes over.
* **MapReduce** is the programming model: a *map* step processes each block where it lives, and a *reduce* step combines the partial results. The idea is to move the computation to the data instead of the data to the computation.
* **YARN** schedules jobs and manages the cluster's resources.

![How HDFS splits and replicates a file across DataNodes](images/d5_hdfs.png)

The catch with MapReduce is that every step writes its results back to disk. For anything iterative, like machine learning or exploratory queries, that is slow.

## What Spark changed

Spark keeps the distributed idea but holds data **in memory** as resilient distributed datasets (RDDs). Operations come in two kinds. **Transformations** (filter, select, group) only describe what to do, and Spark builds them into a plan without running anything. **Actions** (show, count, collect) trigger the actual work. This lazy evaluation lets Spark optimize the whole chain at once. On top of RDDs, **DataFrames** and **Spark SQL** let you work with named columns and plain SQL, which is how most analysts and data engineers use Spark today.

The other big difference from Oracle is when the structure of the data is decided:

* **Schema on write (Oracle):** you create a table with types first. Data that does not fit is rejected at load time.
* **Schema on read (Spark):** the file stays as it is. Spark decides how to interpret the columns at the moment you read it.

Schema on read is wonderful for speed and flexibility. It also means the type check now happens wherever you remember to do it.

## Exploring 155,465 wildlife strikes

For my own dataset I used the FAA National Wildlife Strike Database, which my group also used for our class project: 155,465 reports of aircraft colliding with birds and other wildlife from 2016 through 2025. In Colab, the whole exploration takes a handful of lines:

```python
faa = spark.read.csv("FAA2025.csv", header=True, inferSchema=True)

faa.describe("INCIDENT_YEAR", "HEIGHT", "SPEED", "DISTANCE").show()
faa.groupBy("TIME_OF_DAY").count().orderBy("count", ascending=False).show()

faa.createOrReplaceTempView("FAA_Strikes")
spark.sql("""
    SELECT STATE, COUNT(*) AS Total_Strikes
    FROM FAA_Strikes
    WHERE STATE IS NOT NULL
    GROUP BY STATE
    ORDER BY Total_Strikes DESC
""").show(10)
```

![describe() and the TIME_OF_DAY counts](images/p3_describe_groupby.png)

Two things jumped out. First, the biggest "time of day" group is `NULL`: 76,569 reports, almost half the data, have no time of day recorded. Daytime is the largest known group with 47,425. Any chart of "when strikes happen" built on this column silently describes only half the reports. Second, `describe()` shows that height is filled in for only 64,544 rows, so altitude analysis has the same caveat.

![Strikes by state: Texas 14,909, Florida 13,039, California 10,041](images/p3_strikes_by_state.png)

Texas, Florida and California report the most strikes. That probably says as much about how many flights those states handle as it does about wildlife risk, a reminder that counts are not rates.

Notice what I did not have to do. In Oracle I would create a table, define every column type, and load the file before running a single query. In Spark the CSV stayed a file, `createOrReplaceTempView` gave it a name for the session, and SQL ran directly against it. That convenience is the whole point of schema on read, and also the setup for the problem below.

## The bug: revenue stored as text

We also used the Fortune Global 500 list for 2024. If you read it the simplest way, with only `header=True`, Spark does not guess types at all. Every column comes in as a string:

```python
fortune = spark.read.csv(fortune_file, header=True)
fortune.printSchema()          # RevenueMil: string
fortune.createOrReplaceTempView("FortuneCompanies")

spark.sql("""
    SELECT Company, RevenueMil
    FROM FortuneCompanies
    ORDER BY RevenueMil DESC
""").show(5)
```

![Sorted as text, Huawei, Societe Generale and Bosch come first](images/p3_string_sort.png)

Walmart has the highest revenue on the list, about $648 billion. It did not appear in the top five. Huawei did, at $99,470.30 million.

The query was not broken, it was doing exactly what I asked: sorting **text**. Text sorts character by character, like a dictionary. After the dollar sign, "9" beats "6", so `$99,470.30` lands above `$648,125` no matter how many digits follow. Every company whose revenue starts with a 9 floats to the top.

![Why a text sort puts $99,470.30 above $648,125](images/d6_text_vs_number_sort.png)

My first instinct was the standard fix, `inferSchema=True`, which tells Spark to sample the data and guess types. It would not have helped here, and I tested it to be sure: with `inferSchema=True`, Spark correctly turns `Rank` into an integer, but `RevenueMil` is still a string. Spark can only infer a number if the value looks like one, and `$648,125` contains a dollar sign and a comma. The real fix is to clean the text and then cast it:

```python
spark.sql("""
    SELECT Company,
           CAST(REPLACE(REPLACE(RevenueMil, '$', ''), ',', '') AS DOUBLE) AS RevenueMil
    FROM FortuneCompanies
    ORDER BY RevenueMil DESC
""").show(5)
```

![After the cast: Walmart, Amazon, State Grid, Saudi Aramco, Sinopec Group](images/p3_cast_sort.png)

Now Walmart leads, followed by Amazon, State Grid, Saudi Aramco and Sinopec Group, which matches the published list.

This is the same lesson as part 1 in a new costume. Oracle would have refused to load `$648,125` into a `NUMBER` column and forced me to deal with it on day one. Spark accepted it without complaint and handed me a confident, wrong ranking. **With schema on read, `printSchema()` is not optional.** It is the type check the database used to do for you.

## When I would reach for Spark

* Files too large for one machine, or data that arrives as raw files in a data lake.
* Exploration where creating tables first would slow you down.
* Pipelines that combine SQL with Python, or feed machine learning.

For a few thousand clean, structured rows that need strict integrity, Oracle or any relational database is still the better home.

In **part 4**, the last one, I look at a completely different shape of data: a network of countries and trade flows in Neo4j, where one line of Cypher replaced four SQL joins, and a misspelled property name returned zero instead of an error.

---

*References for this post are collected at the end of part 4.*
