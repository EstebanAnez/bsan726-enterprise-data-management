---
title: "One Pattern Instead of Four Joins"
subtitle: "Graph databases with Neo4j, and a query that returned zero instead of an error"
series: "Notes from Enterprise Data Management, part 4 of 4"
author: "Esteban Añez Velarde"
date: "December 2026"
---

# One Pattern Instead of Four Joins

*Graph databases with Neo4j, and a query that returned zero instead of an error.*

*Part 4 of 4 in my series on what I learned in BSAN 726, Enterprise Data Management.*

The first three posts were about tables: auditing them in [part 1](01-the-query-ran-the-answer-was-wrong.md), turning them into a star schema in [part 2](02-from-transactions-to-a-star-schema.md), and querying raw files with Spark in [part 3](03-schema-on-read-why-spark-thought-huawei-outsold-walmart.md). This last one is about data where the relationships are the main event.

## When relationships are the data

In a relational database, a relationship is something you rebuild at query time. Foreign keys tell you which columns match, and every `JOIN` asks the database to find matching rows, often through an index. For "who bought product X", that is fine. For "which suppliers of my suppliers also supply my competitors", the joins pile up and every hop costs more.

A **graph database** stores relationships directly. Data is a **property graph**:

* **Nodes** are the things (a country, a customer, a product), with labels and properties.
* **Relationships** connect two nodes, have a direction and a type, and can carry their own properties.

Each node knows its neighbors, so following a relationship is a cheap, local step no matter how big the graph gets. That makes graphs a great fit for networks: fraud rings, supply chains, recommendations, and trade.

![The same data as tables and as a graph](images/d7_tables_vs_graph.png)

Graphs are not a replacement for everything. For big aggregate reports over all the data, like "total sales by quarter", a warehouse is still the right tool. The pattern we discussed in class is to keep a relational database for transactions, a warehouse for analysis, and add a graph where the questions are about connections.

## The international trade network

We loaded a 2017 international trade dataset from MIT's Observatory of Economic Complexity into a Neo4j sandbox. Every country is a node, and every exporting country points to each importing country with a `TRADE` relationship that carries the export and import values.

```cypher
LOAD CSV WITH HEADERS FROM '<country file URL>' AS row
WITH row WHERE row.Id IS NOT NULL
MERGE (c:Country {ID: row.Id})
SET c.Country = row.Country,
    c.Continent = row.Continent,
    c.Population = toInteger(row.Population);

LOAD CSV WITH HEADERS FROM '<trade file URL>' AS row
MATCH (c1:Country {ID: row.Source})
MATCH (c2:Country {ID: row.Target})
CREATE (c1)-[:TRADE {YearOfTrade: toInteger(row.Year),
                     TotalExportValue: toFloat(row.export_val),
                     TotalImportValue: toFloat(row.import_val)}]->(c2);
```

The result was 242 country nodes and 54,928 trade relationships. Just like the warehouse in part 2, I checked both counts against the source files before running anything else.

## One question, two languages

Here is the question that made graphs click for me: **which South American countries import from both Brazil and Argentina?**

In Cypher, Neo4j's query language, you draw the shape you are looking for:

```cypher
MATCH (brazil:Country {Country: 'Brazil'})-[:TRADE]->(c:Country)
      <-[:TRADE]-(argentina:Country {Country: 'Argentina'})
WHERE c.Continent = 'South America'
RETURN DISTINCT c.Country AS Country
ORDER BY Country;
```

Read it out loud and it is almost English: Brazil trades to a country, and Argentina trades to that same country. The answer is nine countries: Bolivia, Chile, Colombia, Ecuador, Guyana, Paraguay, Peru, Suriname and Uruguay.

![Nine South American countries import from both Brazil and Argentina](images/p4_brazil_argentina.png)

Now the same question in SQL, if the data lived in a `COUNTRY` table and a `TRADE` table where each row goes from exporter to importer:

```sql
SELECT DISTINCT c.Country
FROM COUNTRY c
JOIN TRADE   t1 ON c.ID = t1.Target
JOIN COUNTRY b  ON t1.Source = b.ID
JOIN TRADE   t2 ON c.ID = t2.Target
JOIN COUNTRY a  ON t2.Source = a.ID
WHERE c.Continent = 'South America'
  AND b.Country = 'Brazil'
  AND a.Country = 'Argentina'
ORDER BY c.Country;
```

Four joins, three copies of the country table and two copies of the trade table, all to express "two arrows pointing at the same node." The Cypher pattern replaces the entire `FROM`, `JOIN` and `ON` section. `WHERE` filters in both languages, and `RETURN` plays the role of `SELECT`. Add a third or fourth hop and the SQL keeps growing while the Cypher pattern just gets one arrow longer.

![Two arrows in Cypher become four joins in SQL](images/d8_pattern_vs_joins.png)

## The mistake: zero is not an error

The graph had its own version of the lesson from parts 1 and 3. Asked how many countries buy from the United States, a GenAI tool produced this query:

```cypher
MATCH (c1:Country)-[r:TRADE]->(c2:Country)
WHERE c1.name = 'United States'
RETURN count(DISTINCT c2.name);
```

It ran without complaint and returned **0**. The United States trades with almost everyone, so zero was obviously wrong, but notice that nothing failed.

The cause is the property name. Our nodes store the name in a property called `Country`, not `name`. Neo4j does not have a fixed table schema the way Oracle does. Asking for a property a node does not have simply returns `null`, and `null = 'United States'` is never true, so every row is filtered out. In Oracle, a misspelled column name stops the query with an error. In Neo4j, it quietly changes the answer.

I found it the same way you check a schema anywhere: by asking the database what it actually contains.

```cypher
CALL db.propertyKeys();
```

The list showed `Country`, `Continent`, `Population`, `ID` and the trade value properties, and no `name`. With the right key the query works:

```cypher
MATCH (c1:Country)-[r:TRADE]->(c2:Country)
WHERE c1.Country = 'United States'
RETURN count(DISTINCT c2.Country) AS Number_of_countries;
```

![210 countries import from the United States](images/p4_us_importers.png)

The answer is 210 countries.

While exploring, I also wrote a query averaging total imports per country by continent. Europe came out on top at about $820 billion per country, and at the bottom of the list sat a continent simply labeled **"America"**, separate from North America, South America and Central America.

![Average imports by continent, including an unexpected 'America' label](images/p4_continent_imports.png)

That is a labeling issue in the source data, exactly like the `' MIDWEST'` customer in part 1. Any continent level chart would split a few countries away from their real region until someone standardizes the label. Different database, same habit: look at the distinct values before you trust a group by.

## What tied the four posts together

Looking back at the semester, the technologies changed every few weeks, but the failure mode never did. Each time, the system gave me a clean, confident answer that was wrong:

* In **SQL**, a join fanned out and inflated team totals by $5,400.
* In the **warehouse**, a regional total differed from the source by $33,582.50 (this time because the warehouse was right).
* In **Spark**, text sorting put Huawei above Walmart.
* In **Neo4j**, a property name that did not exist returned zero.

The fixes were all variations of the same few habits: know what one row represents, check what the schema really contains, reconcile against a total you trust, and never accept "it ran" as proof. Those habits matter more than any single tool, and I think they are most of what separates moving data from engineering it.

If you are a student taking a class like this, my advice is simple: when you get an answer, spend one more minute trying to prove it wrong. That minute is where I learned the most.

---

## References

Apache Software Foundation. (n.d.). *CSV files: Spark SQL data sources guide.* Apache Spark documentation. https://spark.apache.org/docs/latest/sql-data-sources-csv.html

Dean, J., & Ghemawat, S. (2004). MapReduce: Simplified data processing on large clusters. *Proceedings of the 6th Symposium on Operating Systems Design and Implementation (OSDI).* https://research.google/pubs/mapreduce-simplified-data-processing-on-large-clusters/

Federal Aviation Administration. (n.d.). *FAA Wildlife Strike Database.* https://wildlife.faa.gov/home

Hoffer, J. A., Ramesh, V., & Topi, H. (2016). *Modern database management* (12th ed.). Pearson.

Kimball Group. (n.d.). *Dimensional modeling techniques.* https://www.kimballgroup.com/data-warehouse-business-intelligence-resources/kimball-techniques/dimensional-modeling-techniques/

Kimball, R., & Ross, M. (2013). *The data warehouse toolkit: The definitive guide to dimensional modeling* (3rd ed.). Wiley.

Neo4j. (n.d.). *Cypher manual.* https://neo4j.com/docs/cypher-manual/current/

Observatory of Economic Complexity. (n.d.). *The Observatory of Economic Complexity.* https://oec.world/

Oracle. (n.d.). *CREATE TABLE (identity columns).* Oracle Database SQL Language Reference. https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/CREATE-TABLE.html

Zaharia, M., Chowdhury, M., Das, T., Dave, A., Ma, J., McCauley, M., Franklin, M. J., Shenker, S., & Stoica, I. (2012). Resilient distributed datasets: A fault-tolerant abstraction for in-memory cluster computing. *Proceedings of the 9th USENIX Symposium on Networked Systems Design and Implementation (NSDI).* https://www.usenix.org/conference/nsdi12/technical-sessions/presentation/zaharia

*Code for all four posts is in my GitHub repository: [github.com/EstebanAnez/bsan726-enterprise-data-management](https://github.com/EstebanAnez/bsan726-enterprise-data-management).*
