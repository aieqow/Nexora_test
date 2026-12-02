-- Idempotent extension of the supplied SQLite model. No application data is deleted.
CREATE TABLE IF NOT EXISTS web_version_tariffs (
 request_id INTEGER NOT NULL, version_no INTEGER NOT NULL, item_ordinal INTEGER NOT NULL,
 tariff_id INTEGER NOT NULL REFERENCES tariffs(id), price NUMERIC NOT NULL CHECK(price>=0),
 period TEXT NOT NULL CHECK(period IN ('month','year')), is_confirmed INTEGER NOT NULL CHECK(is_confirmed IN (0,1)),
 PRIMARY KEY(request_id,version_no,item_ordinal,tariff_id),
 FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no));
CREATE TABLE IF NOT EXISTS web_position_reviews (
 request_id INTEGER NOT NULL, version_no INTEGER NOT NULL, item_id INTEGER NOT NULL,
 user_id INTEGER NOT NULL REFERENCES users(id), decision TEXT NOT NULL CHECK(decision IN ('confirmed','return')),
 note TEXT NOT NULL CHECK(length(trim(note))>0), created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(request_id,version_no,item_id), FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no));
CREATE TABLE IF NOT EXISTS web_role_assignments (
 role_code TEXT NOT NULL REFERENCES roles(code), department_id INTEGER NOT NULL REFERENCES departments(id), user_id INTEGER NOT NULL,
 PRIMARY KEY(role_code,department_id), FOREIGN KEY(user_id,role_code) REFERENCES user_roles(user_id,role_code));
CREATE TABLE IF NOT EXISTS web_admin_audit (
 id INTEGER PRIMARY KEY, actor_id INTEGER NOT NULL REFERENCES users(id), action TEXT NOT NULL, details TEXT NOT NULL, created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS web_catalog (
 category TEXT NOT NULL CHECK(category IN ('equipment','software')), name TEXT NOT NULL,
 PRIMARY KEY(category,name));
INSERT OR IGNORE INTO web_catalog VALUES ('equipment','Ноутбук'),('equipment','Монитор'),('equipment','Системный блок'),('equipment','MacBook'),('software','Figma (Editor)'),('software','Офисное ПО'),('software','Средство разработки');
-- Allocation rows are the per-pool source of occupied capacity. Imported baseline allocations
-- have funding_source=unknown and count against the departmental limit.
DROP VIEW IF EXISTS v_bi_department_balance;
DROP VIEW IF EXISTS v_department_available;
CREATE VIEW v_department_available AS
SELECT l.pool_id,l.department_id,d.name AS department_name,l.is_demo,
 l.vcpu_limit-COALESCE(a.vcpu,0)+l.fund_vcpu_used-COALESCE(b.vcpu,0) AS vcpu_free,
 l.ram_limit-COALESCE(a.ram_gb,0)+l.fund_ram_used-COALESCE(b.ram_gb,0) AS ram_free,
 l.hdd_limit-COALESCE(a.hdd_gb,0)+l.fund_hdd_used-COALESCE(b.hdd_gb,0) AS hdd_free
FROM department_limits l JOIN departments d ON d.id=l.department_id
LEFT JOIN (SELECT department_id,pool_id,SUM(vcpu-released_vcpu) vcpu,SUM(ram_gb-released_ram) ram_gb,SUM(hdd_gb-released_hdd) hdd_gb FROM resource_allocations GROUP BY department_id,pool_id) a ON a.pool_id=l.pool_id AND a.department_id=l.department_id
LEFT JOIN (SELECT r.department_id,b.pool_id,SUM(b.vcpu) vcpu,SUM(b.ram_gb) ram_gb,SUM(b.hdd_gb) hdd_gb FROM resource_reservations b JOIN requests r ON r.id=b.request_id WHERE b.released_at IS NULL AND b.funding_source='department' GROUP BY r.department_id,b.pool_id) b ON b.pool_id=l.pool_id AND b.department_id=l.department_id;
CREATE VIEW v_bi_department_balance AS
SELECT l.*,COALESCE(a.vcpu,0) AS vcpu_used,COALESCE(a.ram_gb,0) AS ram_used,COALESCE(a.hdd_gb,0) AS hdd_used,
 v.vcpu_free,v.ram_free,v.hdd_free,
 l.vcpu_limit-COALESCE(a.vcpu,0)+l.fund_vcpu_used-v.vcpu_free AS vcpu_reserved,
 l.ram_limit-COALESCE(a.ram_gb,0)+l.fund_ram_used-v.ram_free AS ram_reserved,
 l.hdd_limit-COALESCE(a.hdd_gb,0)+l.fund_hdd_used-v.hdd_free AS hdd_reserved
FROM department_limits l JOIN v_department_available v ON v.pool_id=l.pool_id AND v.department_id=l.department_id
LEFT JOIN (SELECT department_id,pool_id,SUM(vcpu-released_vcpu) vcpu,SUM(ram_gb-released_ram) ram_gb,SUM(hdd_gb-released_hdd) hdd_gb FROM resource_allocations GROUP BY department_id,pool_id) a ON a.pool_id=l.pool_id AND a.department_id=l.department_id;
