/* =====================================================================
   Data quality audit with SQL (Oracle)
   Author: Esteban Añez Velarde
   Blog post: "The Query Ran. The Answer Was Wrong." (blog/01)

   Runs against a small practice retail schema used in BSAN 726:
   PUR_CUSTOMER, PUR_PRODUCT, PUR_SALES, PUR_SALESPERSON, PUR_SALES_CONTACT.
   The data itself belongs to the course and is not included here.
   ===================================================================== */


/* 1. Inconsistent category labels ---------------------------------- */

-- Exact match undercounts when values carry stray spaces or mixed case
SELECT COUNT(*) AS MIDWEST_COUNT
FROM PUR_CUSTOMER
WHERE REGION = 'MIDWEST';

-- Brackets make invisible spaces visible; group the near duplicates
SELECT '[' || REGION || ']' AS STORED_REGION,
       COUNT(*) AS CUSTOMER_COUNT
FROM PUR_CUSTOMER
WHERE UPPER(TRIM(REGION)) = 'MIDWEST'
GROUP BY REGION
ORDER BY REGION;

-- Option A: fix the query, leave the data alone
SELECT COUNT(*) AS MIDWEST_COUNT
FROM PUR_CUSTOMER
WHERE UPPER(TRIM(REGION)) = 'MIDWEST';

-- Option B: standardize the data (confirm the format with the data owner first)
UPDATE PUR_CUSTOMER
SET REGION = 'MIDWEST'
WHERE UPPER(TRIM(REGION)) = 'MIDWEST'
  AND REGION <> 'MIDWEST';


/* 2. Join fan out: reconcile parts against the whole --------------- */

-- Team totals straight through a one to many join (inflated)
SELECT sp.MANAGER, SUM(s.TOTAL_AMOUNT) AS TEAM_SALES
FROM PUR_SALES s
JOIN PUR_SALES_CONTACT sc ON s.SALES_ID = sc.SALES_ID
JOIN PUR_SALESPERSON sp ON sc.SALESPERSON_ID = sp.SALESPERSON_ID
GROUP BY sp.MANAGER;

-- The number the teams must add up to
SELECT SUM(TOTAL_AMOUNT) AS COMPANY_TOTAL
FROM PUR_SALES;

-- Which sales were counted more than once per manager?
SELECT s.SALES_ID, sp.MANAGER, s.TOTAL_AMOUNT,
       COUNT(*) AS TIMES_COUNTED
FROM PUR_SALES s
JOIN PUR_SALES_CONTACT sc ON s.SALES_ID = sc.SALES_ID
JOIN PUR_SALESPERSON sp ON sc.SALESPERSON_ID = sp.SALESPERSON_ID
GROUP BY s.SALES_ID, sp.MANAGER, s.TOTAL_AMOUNT
HAVING COUNT(*) > 1
ORDER BY s.SALES_ID;

-- Fix: one row per manager and sale before summing; grand total printed alongside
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


/* 3. Business rule checks ------------------------------------------ */

-- Products priced below their standard cost
SELECT PRODUCT_ID, PRODUCT_NAME, STANDARD_COST, LIST_PRICE
FROM PUR_PRODUCT
WHERE LIST_PRICE < STANDARD_COST;

-- Sales whose implied quantity (total / unit price) is not a whole number
SELECT SALES_ID, UNIT_PRICE, TOTAL_AMOUNT,
       ROUND(TOTAL_AMOUNT / NULLIF(UNIT_PRICE, 0), 2) AS IMPLIED_QUANTITY
FROM PUR_SALES
WHERE UNIT_PRICE <> 0
  AND MOD(TOTAL_AMOUNT, UNIT_PRICE) <> 0
ORDER BY SALES_ID;
