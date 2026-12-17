---
title: "The Query Ran. The Answer Was Wrong."
subtitle: "Auditing data quality with SQL, and the $5,400 a join counted twice"
series: "Notes from Enterprise Data Management, part 1 of 4"
author: "Esteban Añez Velarde"
date: "December 2026"
---

# The Query Ran. The Answer Was Wrong.

*Auditing data quality with SQL, and the $5,400 a join counted twice.*

*Part 1 of 4 in my series on what I learned in BSAN 726, Enterprise Data Management, at the University of Kansas.*

This fall I took a graduate class on enterprise data management. We profiled messy datasets, designed databases, wrote a lot of SQL in Oracle, built a small data warehouse, loaded a trade network into Neo4j and ran Spark in Google Colab. I am writing four short posts about what stuck with me, using my own work as the examples.

If I had to keep only one lesson from the whole semester, it would be this one: **a query that runs without an error is not the same as a query that is right.** Oracle will happily return a clean, confident number that is wrong. This first post is about how I learned to catch that.

## Profile before you trust

Before writing any analysis, we profiled our data. Profiling just means looking at what is actually in each column instead of what the column name promises. A few checks do most of the work:

* **Completeness:** how many values are missing or blank?
* **Uniqueness:** does a column that should identify a row really have one distinct value per row?
* **Valid values:** does a category column contain only the categories you expect, spelled one way?
* **Consistency with the source:** do totals in your result add back up to the totals in the raw table?

When profiling finds a problem, the fix usually falls into one of three buckets. **Parsing** pulls pieces out of messy text (a ZIP code out of a full address). **Correction** fixes values that are wrong or missing. **Standardization** makes the same thing look the same everywhere (KS, Kansas and ks become KS). Naming the bucket helps, because each one has a different owner in a business. Marketing can confirm what "MIDWEST" should look like, but only Finance can confirm whether a price is a typo.

![Three kinds of data cleaning: parsing, correction and standardization](images/d1_cleaning_buckets.png)

## Example 1: seven customers, but SQL found five

We worked with a small practice database for an electronics retailer: customers, products, sales, salespeople and commissions. Marketing believed seven customers lived in the MIDWEST region. A simple count disagreed:

```sql
SELECT COUNT(*) AS MIDWEST_COUNT
FROM PUR_CUSTOMER
WHERE REGION = 'MIDWEST';
```

That returned 5. The data was not lying, it just was not stored the way the query assumed. To see the problem I wrapped each stored value in brackets, which makes invisible spaces visible, and grouped everything that looks like MIDWEST once you ignore case and spacing:

```sql
SELECT '[' || REGION || ']' AS STORED_REGION,
       COUNT(*) AS CUSTOMER_COUNT
FROM PUR_CUSTOMER
WHERE UPPER(TRIM(REGION)) = 'MIDWEST'
GROUP BY REGION
ORDER BY REGION;
```

![Result: one value with a leading space, five clean values and one in mixed case](images/p1_region_brackets.png)

There it was: one customer stored as `[ MIDWEST]` with a leading space and one stored as `[Midwest]` in mixed case. Two ways to fix it, and they are not the same decision:

1. **Fix the query and leave the data alone:** filter on `UPPER(TRIM(REGION)) = 'MIDWEST'`. This returns 7 right away and changes nothing in the source.
2. **Fix the data:** standardize the stored values so every future query works.

```sql
UPDATE PUR_CUSTOMER
SET REGION = 'MIDWEST'
WHERE UPPER(TRIM(REGION)) = 'MIDWEST'
  AND REGION <> 'MIDWEST';
```

![After the update, the original simple query returns 7](images/p1_midwest_fixed_count.png)

The first option is a patch, the second is a cure. In a real company I would do the first one today and ask the data owner for permission to do the second, because changing source data affects every report built on it. This exact problem came back later in the semester when I built a warehouse on the same data, which is the subject of part 2.

## The mistake: a join that counted $5,400 twice

This is the example that changed how I write SQL.

A sales director wanted total sales handled by each manager's team. A GenAI tool suggested this query, and it looks perfectly reasonable:

```sql
SELECT sp.MANAGER, SUM(s.TOTAL_AMOUNT) AS TEAM_SALES
FROM PUR_SALES s
JOIN PUR_SALES_CONTACT sc ON s.SALES_ID = sc.SALES_ID
JOIN PUR_SALESPERSON sp ON sc.SALESPERSON_ID = sp.SALESPERSON_ID
GROUP BY sp.MANAGER;
```

![GenAI's team totals: John 49,166.25, Greg 44,059.50, Jane 50,723.75](images/p1_genai_team_sales.png)

It ran in milliseconds and returned three tidy numbers. The habit that saved me was simple: **check the parts against the whole.** The three team totals add up to $143,949.50. The company's total sales, straight from the sales table, is $138,549.50.

![Company total from PUR_SALES: 138,549.50](images/p1_company_total.png)

The teams had "sold" $5,400 more than the company did. That is impossible, so the query was wrong.

The reason is the join. A sale can involve more than one salesperson, so the sales contact table can hold two rows for the same sale. When you join sales to that table, the sale row is copied once per salesperson, and `SUM` adds the copied amount twice. Engineers call this **join fan out**: joining across a one to many relationship multiplies the rows on the "one" side.

![How join fan out duplicates a sale](images/d2_fan_out.png)

To find the guilty rows I counted how many times each sale appeared per manager:

```sql
SELECT s.SALES_ID, sp.MANAGER, s.TOTAL_AMOUNT,
       COUNT(*) AS TIMES_COUNTED
FROM PUR_SALES s
JOIN PUR_SALES_CONTACT sc ON s.SALES_ID = sc.SALES_ID
JOIN PUR_SALESPERSON sp ON sc.SALESPERSON_ID = sp.SALESPERSON_ID
GROUP BY s.SALES_ID, sp.MANAGER, s.TOTAL_AMOUNT
HAVING COUNT(*) > 1
ORDER BY s.SALES_ID;
```

![Three sales, each counted twice: 2,160 + 2,160 + 1,080 = 5,400](images/p1_times_counted.png)

Three sales each had two salespeople reporting to the same manager. Their amounts, 2,160 plus 2,160 plus 1,080, add up to exactly the $5,400 gap. The fix is to keep one row per manager and sale **before** summing:

```sql
WITH MANAGER_SALES AS (
    SELECT DISTINCT sp.MANAGER, s.SALES_ID, s.TOTAL_AMOUNT
    FROM PUR_SALES s
    JOIN PUR_SALES_CONTACT sc ON s.SALES_ID = sc.SALES_ID
    JOIN PUR_SALESPERSON sp ON sc.SALESPERSON_ID = sp.SALESPERSON_ID
)
SELECT MANAGER,
       SUM(TOTAL_AMOUNT) AS TEAM_SALES,
       SUM(SUM(TOTAL_AMOUNT)) OVER () AS CORRECTED_TOTAL
FROM MANAGER_SALES
GROUP BY MANAGER
ORDER BY MANAGER;
```

![Corrected team totals now add up to 138,549.50](images/p1_corrected_team_sales.png)

The window function in the last column is a small trick I like: it prints the grand total next to every team, so the proof that the numbers reconcile sits right inside the result.

The same pattern showed up again on a different database, where GenAI counted how many restaurants each customer had ordered from with `COUNT(o.RNUM)`. That counts order rows, not restaurants. One customer showed 10 restaurants when his orders came from only 4. `COUNT(DISTINCT o.RNUM)` fixed it. Different tables, same lesson: **ask what one row represents after every join.**

I also have a mistake of my own to own up to. On that restaurant question I explained the `COUNT(DISTINCT ...)` fix in words, ran it, and moved on without pasting the corrected query into my write up. My professor took a point off with a short comment asking where the query was. It was a fair hit. In a real job, a fix that lives only in my head cannot be reviewed, rerun or trusted by anyone else. Now I treat "show the code that produced the number" as part of the answer, not decoration.

## Other things the audit turned up

Once I started looking, the same small database had more surprises:

* A product listed at $15 with a standard cost of $100. Before "fixing" it, I would ask Pricing and Finance whether it is a typo or a deliberate clearance price.
* Four sales where total amount divided by unit price is not a whole number (for example 1,607.50 / 800 = 2.01 units). The table has no quantity column, so the implied quantity is the only way to notice. Billing would need to check the original invoices for discounts.

```sql
SELECT SALES_ID, UNIT_PRICE, TOTAL_AMOUNT,
       ROUND(TOTAL_AMOUNT / NULLIF(UNIT_PRICE, 0), 2) AS IMPLIED_QUANTITY
FROM PUR_SALES
WHERE UNIT_PRICE <> 0
  AND MOD(TOTAL_AMOUNT, UNIT_PRICE) <> 0
ORDER BY SALES_ID;
```

![Four sales with fractional implied quantities](images/p1_implied_quantity.png)

## What I do differently now

* I run one reconciliation check before I trust any aggregate: parts against the whole, or row counts before and after a join.
* I say out loud what one row means after every join.
* I compare text values with `UPPER(TRIM(...))` until I have proof the column is clean.
* I treat GenAI SQL like a confident intern's first draft. It is often close, and close is exactly what makes it dangerous.

In **part 2**, I take this same messy data and build a star schema warehouse on top of it, and the MIDWEST problem shows up again, this time as a $33,582.50 difference that turned out to be the warehouse doing its job.

---

*The database in this post is a small practice dataset from class, not real customer data. Queries are my own work from the course.*
