USE hospital_db;

select count(*) from encounters;

select count(*) from patients;

select count(*) from payers;

select count(*) from procedures;


select * from encounters
limit 10;

SET SQL_SAFE_UPDATES = 0;

-- Adding Length of Stay Column (Calculate how long each encounter lasted)

ALTER TABLE encounters ADD COLUMN length_of_stay_hours FLOAT;

UPDATE encounters 
SET length_of_stay_hours = TIMESTAMPDIFF(HOUR, START, STOP);

SELECT COUNT(*) FROM encounters WHERE length_of_stay_hours <= 0;

-- Checking for null or zero costs (Identify and fix invalid cost values)

SELECT COUNT(*) FROM encounters WHERE TOTAL_CLAIM_COST IS NULL;
SELECT COUNT(*) FROM encounters WHERE TOTAL_CLAIM_COST = 0;

UPDATE encounters SET PAYER_COVERAGE = 0 WHERE PAYER_COVERAGE IS NULL;

-- Adding Uncovered Cost Column (Calculate the gap between total cost and what insurance paid)

ALTER TABLE encounters ADD COLUMN uncovered_cost DECIMAL(10,2);

UPDATE encounters 
SET uncovered_cost = TOTAL_CLAIM_COST - PAYER_COVERAGE;

UPDATE encounters 
SET uncovered_cost = 0 
WHERE uncovered_cost < 0;

-- Creating Age Groups. (Categorize patients by age)

ALTER TABLE patients ADD COLUMN age_group VARCHAR(20);

UPDATE patients 
SET age_group = CASE
    WHEN TIMESTAMPDIFF(YEAR, BIRTHDATE, COALESCE(DEATHDATE, CURDATE())) < 18 THEN '0-17'
    WHEN TIMESTAMPDIFF(YEAR, BIRTHDATE, COALESCE(DEATHDATE, CURDATE())) BETWEEN 18 AND 35 THEN '18-35'
    WHEN TIMESTAMPDIFF(YEAR, BIRTHDATE, COALESCE(DEATHDATE, CURDATE())) BETWEEN 36 AND 50 THEN '36-50'
    WHEN TIMESTAMPDIFF(YEAR, BIRTHDATE, COALESCE(DEATHDATE, CURDATE())) BETWEEN 51 AND 65 THEN '51-65'
    ELSE '66+'
END;

-- Clean Patient Demographics

SELECT 
    COUNT(*) AS total,
    COUNT(CASE WHEN GENDER IS NULL OR GENDER = '' THEN 1 END) AS missing_gender,
    COUNT(CASE WHEN RACE IS NULL OR RACE = '' THEN 1 END) AS missing_race
FROM patients;

UPDATE patients 
SET GENDER = 'Unknown' 
WHERE GENDER IS NULL OR GENDER = '';

UPDATE patients 
SET RACE = 'Unknown' 
WHERE RACE IS NULL OR RACE = '';

UPDATE patients 
SET ETHNICITY = 'Unknown' 
WHERE ETHNICITY IS NULL OR ETHNICITY = '';

-- Remove Test/Invalid Encounters. (Filter out obvious test or bad data)

DELETE FROM encounters WHERE length_of_stay_hours < 0;

SELECT COUNT(*) 
FROM encounters e
LEFT JOIN patients p ON e.PATIENT = p.Id
WHERE p.Id IS NULL;

-- Adding Payer Classification. (Categorize payers into meaningful groups)

ALTER TABLE payers ADD COLUMN payer_type VARCHAR(50);

UPDATE payers 
SET payer_type = CASE
    WHEN NAME = 'NO_INSURANCE' THEN 'Uninsured'
    WHEN NAME IN ('Medicare', 'Medicaid', 'Dual Eligible') THEN 'Government'
    ELSE 'Commercial'
END;

-- Check your core metrics still make sense:

SELECT 
    COUNT(*) AS total_encounters,
    AVG(TOTAL_CLAIM_COST) AS avg_cost,
    MIN(START) AS earliest_date,
    MAX(STOP) AS latest_date
FROM encounters;

--  Verify your new columns exist and have values:

SELECT 
    COUNT(*) AS total,
    COUNT(length_of_stay_hours) AS has_duration,
    COUNT(uncovered_cost) AS has_uncovered,
    AVG(uncovered_cost) AS avg_uncovered
FROM encounters;

--  Spot-check age groups:

SELECT age_group, COUNT(*) 
FROM patients 
GROUP BY age_group;


select * from encounters
limit 10;

-- OBJECTIVE 1: ENCOUNTERS OVERVIEW

-- a. How many total encounters occurred each year?

select YEAR(start) AS year, COUNT(*) AS total_encounters 
FROM encounters 
GROUP BY YEAR(start) 
ORDER BY year;

-- b. For each year, what percentage of all encounters belonged to each encounter class
-- (ambulatory, outpatient, wellness, urgent care, emergency, and inpatient)?

SELECT YEAR(e.START) AS encounter_year,e.ENCOUNTERCLASS,COUNT(*) AS class_count,
ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (PARTITION BY YEAR(e.START)), 2) AS percentage
FROM encounters e
GROUP BY YEAR(e.START), e.ENCOUNTERCLASS
ORDER BY encounter_year, percentage DESC;

-- c. What percentage of encounters were over 24 hours versus under 24 hours?

SELECT 
    CASE 
		WHEN length_of_stay_hours >= 24 THEN '24 Hours or More'
		ELSE 'Under 24 Hours'
END AS duration_category,
COUNT(*) AS encounter_count,
ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM encounters), 2) AS percentage
FROM encounters
GROUP BY duration_category;

-- OBJECTIVE 2: COST & COVERAGE INSIGHTS

-- a. How many encounters had zero payer coverage, and what percentage of total encounters does this represent?

SELECT COUNT(*) AS zero_coverage_count,
ROUND(COUNT(*) * 100.0 / (SELECT COUNT(*) FROM encounters), 2) AS percentage_of_total
FROM encounters
WHERE PAYER_COVERAGE = 0;

-- b. What are the top 10 most frequent procedures performed and the average base cost for each?
SELECT CODE,DESCRIPTION,COUNT(*) AS frequency,
ROUND(AVG(BASE_COST), 2) AS avg_base_cost
FROM procedures
GROUP BY CODE, DESCRIPTION
ORDER BY frequency DESC
LIMIT 10;

-- c. What are the top 10 procedures with the highest average base cost and the number of times they were performed?
SELECT CODE,DESCRIPTION,COUNT(*) AS frequency,
ROUND(AVG(BASE_COST), 2) AS avg_base_cost
FROM procedures
GROUP BY CODE, DESCRIPTION
HAVING COUNT(*) >= 5
ORDER BY avg_base_cost DESC
LIMIT 10;

-- d. What is the average total claim cost for encounters, broken down by payer?
SELECT 
    p.NAME AS payer_name,
    p.payer_type,
    COUNT(*) AS encounter_count,
    ROUND(AVG(e.TOTAL_CLAIM_COST), 2) AS avg_claim_cost,
    ROUND(SUM(e.TOTAL_CLAIM_COST), 2) AS total_claim_cost
FROM encounters e
JOIN payers p ON e.PAYER = p.Id
GROUP BY p.NAME, p.payer_type
ORDER BY avg_claim_cost DESC;


-- OBJECTIVE 3: PATIENT BEHAVIOR ANALYSIS

-- a. How many unique patients were admitted each quarter over time?

SELECT 
    YEAR(START) AS year,
    QUARTER(START) AS quarter,
    COUNT(DISTINCT PATIENT) AS unique_patients,
    COUNT(*) AS total_encounters
FROM encounters
WHERE ENCOUNTERCLASS = 'inpatient'
GROUP BY YEAR(START), QUARTER(START)
ORDER BY year, quarter;

-- b. How many patients were readmitted within 30 days of a previous encounter?

SELECT
    COUNT(DISTINCT e1.PATIENT) AS readmitted_patients,
    COUNT(DISTINCT e1.Id) AS readmission_encounters,
    ROUND(
        COUNT(DISTINCT e1.Id) * 100.0 /
        (SELECT COUNT(*)
         FROM encounters
         WHERE ENCOUNTERCLASS = 'inpatient'),
        2
    ) AS readmission_percentage
FROM encounters e1
WHERE e1.ENCOUNTERCLASS = 'inpatient'
  AND EXISTS (
      SELECT 1
      FROM encounters e2
      WHERE e2.PATIENT = e1.PATIENT
        AND e2.ENCOUNTERCLASS = 'inpatient'
        AND e2.STOP < e1.START
        AND TIMESTAMPDIFF(DAY, e2.STOP, e1.START) <= 30
  );

-- c. Which patients had the most readmissions?

SELECT
    p.Id AS patient_id,
    CONCAT(p.FIRST, ' ', p.LAST) AS patient_name,
    COUNT(DISTINCT e1.Id) AS readmission_count
FROM encounters e1
JOIN patients p
    ON e1.PATIENT = p.Id
WHERE e1.ENCOUNTERCLASS = 'inpatient'
  AND EXISTS (
      SELECT 1
      FROM encounters e2
      WHERE e2.PATIENT = e1.PATIENT
        AND e2.ENCOUNTERCLASS = 'inpatient'
        AND e2.STOP < e1.START
        AND TIMESTAMPDIFF(DAY, e2.STOP, e1.START) <= 30
  )
GROUP BY
    p.Id,
    p.FIRST,
    p.LAST
ORDER BY readmission_count DESC
LIMIT 10;




select * from encounters;

select * from patients;

select * from payers;

select * from procedures;

  

