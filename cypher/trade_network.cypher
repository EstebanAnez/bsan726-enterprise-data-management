// =====================================================================
// International trade network in Neo4j (Cypher)
// Author: Esteban Añez Velarde
// Blog post: "One Pattern Instead of Four Joins" (blog/04)
//
// Data: 2017 bilateral trade from the Observatory of Economic Complexity,
// published as CSV files at github.com/KarAnalytics/InternationalTrade2017
// Model: (:Country)-[:TRADE {TotalExportValue, TotalImportValue}]->(:Country)
//        direction goes from the exporting country to the importing country
// =====================================================================

// ---- Load -----------------------------------------------------------
LOAD CSV WITH HEADERS FROM
  'https://raw.githubusercontent.com/KarAnalytics/InternationalTrade2017/main/country_names_with_info_and_latlong.csv' AS row
WITH row WHERE row.Id IS NOT NULL
MERGE (c:Country {ID: row.Id})
SET c.Country = row.Country,
    c.Continent = row.Continent,
    c.Population = toInteger(row.Population);

LOAD CSV WITH HEADERS FROM
  'https://raw.githubusercontent.com/KarAnalytics/InternationalTrade2017/main/edges_trade_2017_simple.csv' AS row
MATCH (c1:Country {ID: row.Source})
MATCH (c2:Country {ID: row.Target})
CREATE (c1)-[:TRADE {YearOfTrade: toInteger(row.Year),
                     TotalExportValue: toFloat(row.export_val),
                     TotalImportValue: toFloat(row.import_val)}]->(c2);

// ---- Check the import ----------------------------------------------
MATCH (c:Country) RETURN count(c) AS Countries;                       // 242
MATCH (:Country)-[r:TRADE]->(:Country) RETURN count(r) AS Trades;     // 54,928
CALL db.propertyKeys();                                               // what properties really exist

// ---- Most connected countries (aggregation + sort + limit) ---------
MATCH (c1:Country)-[:TRADE]->(c2:Country)
RETURN c1.Country AS Country, count(DISTINCT c2) AS Number_of_trade_partners
ORDER BY Number_of_trade_partners DESC
LIMIT 10;

// ---- Largest South American exporters over 10M people (property filter)
MATCH (c1:Country)-[r:TRADE]->(:Country)
WHERE c1.Continent = 'South America' AND c1.Population > 10000000
RETURN c1.Country AS Country, c1.Population AS Population,
       ROUND(sum(r.TotalExportValue) / 1000000000, 2) AS Total_exports_in_billions
ORDER BY Total_exports_in_billions DESC;

// ---- Average imports per country by continent (two step aggregation)
MATCH (c1:Country)-[r:TRADE]->(:Country)
WHERE c1.Continent IS NOT NULL
WITH c1, sum(r.TotalImportValue) AS Country_imports
RETURN c1.Continent AS Continent,
       ROUND(avg(Country_imports) / 1000000000, 2) AS Average_country_imports_in_billions
ORDER BY Average_country_imports_in_billions DESC;

// ---- South American countries importing from both Brazil and Argentina
// Two relationships into the same node replace four SQL joins
MATCH (brazil:Country {Country: 'Brazil'})-[:TRADE]->(c:Country)
      <-[:TRADE]-(argentina:Country {Country: 'Argentina'})
WHERE c.Continent = 'South America'
RETURN DISTINCT c.Country AS Country
ORDER BY Country;

// Equivalent SQL, for comparison, if the data lived in COUNTRY and TRADE tables:
//   SELECT DISTINCT c.Country
//   FROM COUNTRY c
//   JOIN TRADE t1 ON c.ID = t1.Target   JOIN COUNTRY b ON t1.Source = b.ID
//   JOIN TRADE t2 ON c.ID = t2.Target   JOIN COUNTRY a ON t2.Source = a.ID
//   WHERE c.Continent = 'South America' AND b.Country = 'Brazil' AND a.Country = 'Argentina'
//   ORDER BY c.Country;

// ---- A query that runs but is wrong ---------------------------------
// Returns 0: the node property is "Country", not "name".
// A missing property evaluates to null, so the filter silently drops every row.
MATCH (c1:Country)-[:TRADE]->(c2:Country)
WHERE c1.name = 'United States'
RETURN count(DISTINCT c2.name);

// Fixed: 210 countries import from the United States
MATCH (c1:Country)-[:TRADE]->(c2:Country)
WHERE c1.Country = 'United States'
RETURN count(DISTINCT c2.Country) AS Number_of_countries;
