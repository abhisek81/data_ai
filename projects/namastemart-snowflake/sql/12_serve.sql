-- =========================================================
-- Chapter 12: Serve the business
-- =========================================================
USE SCHEMA NAMASTEMART.MARTS;

-- 1. Daily revenue, and the change from the day before
SELECT d.full_date, d.day_name,
       COUNT(DISTINCT f.order_id) AS orders,
       SUM(f.line_amount) AS revenue,
       ROUND(revenue / orders, 2) AS avg_order_value,
       ROUND((revenue - LAG(revenue) OVER (ORDER BY d.full_date)) * 100 / LAG(revenue) OVER (ORDER BY d.full_date), 1) AS change_pct
FROM FACT_SALES f
JOIN DIM_DATE d ON d.date_key = f.date_key
WHERE f.status <> 'CANCELLED'
GROUP BY d.full_date, d.day_name
ORDER BY d.full_date;

-- 2. Which categories bring the money?
SELECT p.category,
       SUM(f.line_amount) AS revenue,
       ROUND(RATIO_TO_REPORT(revenue) OVER () * 100, 1) AS share_pct
FROM FACT_SALES f
JOIN DIM_PRODUCT p ON p.product_id = f.product_id
WHERE f.status <> 'CANCELLED'
GROUP BY p.category
ORDER BY revenue DESC;

-- 3. Top 5 customers, with the city they live in today
SELECT c.full_name, c.city,
       COUNT(DISTINCT f.order_id) AS orders,
       SUM(f.line_amount) AS revenue
FROM FACT_SALES f
JOIN DIM_CUSTOMER c ON c.customer_id = f.customer_id AND c.is_current
WHERE f.status <> 'CANCELLED'
GROUP BY c.full_name, c.city
ORDER BY revenue DESC
LIMIT 5;

-- 4. Payment methods: share of orders and cancellation rate
SELECT payment_method,
       COUNT(DISTINCT order_id) AS orders,
       ROUND(COUNT(DISTINCT IFF(status = 'CANCELLED', order_id, NULL)) * 100 / orders, 1) AS cancel_pct
FROM FACT_SALES
GROUP BY payment_method
ORDER BY orders DESC;

-- 5. Website conversion per day, from the clickstream
SELECT event_ts::DATE AS event_date,
       COUNT(DISTINCT session_id) AS sessions,
       COUNT(DISTINCT IFF(event_type = 'purchase', session_id, NULL)) AS purchase_sessions,
       ROUND(purchase_sessions * 100 / sessions, 1) AS conversion_pct
FROM CLEAN.EVENTS
GROUP BY event_date
ORDER BY event_date;

-- 6. How many customers came back on another day?
SELECT COUNT(*) AS customers,
       COUNT_IF(active_days > 1) AS repeat_customers,
       ROUND(repeat_customers * 100 / customers, 1) AS repeat_pct
FROM (SELECT customer_id, COUNT(DISTINCT date_key) AS active_days
      FROM FACT_SALES
      WHERE status <> 'CANCELLED'
      GROUP BY customer_id);
