CREATE TABLE roles (
    code  VARCHAR(30)  PRIMARY KEY,
    title VARCHAR(100) NOT NULL
);
CREATE TABLE departments (
    id   INTEGER PRIMARY KEY AUTOINCREMENT,
    name VARCHAR(150) NOT NULL UNIQUE
);
CREATE TABLE users (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    login         VARCHAR(50)  NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    full_name     VARCHAR(150) NOT NULL,
    role_code     VARCHAR(30)  NOT NULL,
    department_id INT NULL,
    is_active     BOOLEAN NOT NULL DEFAULT TRUE,
    FOREIGN KEY (role_code)     REFERENCES roles(code),
    FOREIGN KEY (department_id) REFERENCES departments(id)
);
CREATE TABLE request_statuses (
    code  VARCHAR(30)  PRIMARY KEY,
    title VARCHAR(100) NOT NULL
);
CREATE TABLE approval_route (
    step_order INT PRIMARY KEY,
    role_code  VARCHAR(30)  NOT NULL,
    title      VARCHAR(100) NOT NULL,
    FOREIGN KEY (role_code) REFERENCES roles(code)
);
CREATE TABLE tariffs (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    resource   VARCHAR(20) NOT NULL,
    price      DECIMAL(14,4) NOT NULL,
    period     VARCHAR(10) NOT NULL,
    valid_from DATE NOT NULL,
 is_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
 confirmation_note VARCHAR(255) NULL,
    UNIQUE (resource, valid_from),
    CHECK (resource IN ('vcpu','ram_gb','hdd_gb','neuro_license','waf_service')),
    CHECK (price >= 0),
    CHECK (period IN ('month','year'))
);
CREATE TABLE resource_pools (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    name       VARCHAR(100) NOT NULL UNIQUE,
    vcpu_total DECIMAL(22,10) NOT NULL,
    ram_total  DECIMAL(22,10) NOT NULL,
    hdd_total  DECIMAL(22,10) NOT NULL,
    vcpu_used  DECIMAL(22,10) NOT NULL DEFAULT 0,
    ram_used   DECIMAL(22,10) NOT NULL DEFAULT 0,
    hdd_used   DECIMAL(22,10) NOT NULL DEFAULT 0,
 is_demo BOOLEAN NOT NULL DEFAULT FALSE,
    CHECK (vcpu_total >= 0 AND ram_total >= 0 AND hdd_total >= 0),
    CHECK (vcpu_used  >= 0 AND ram_used  >= 0 AND hdd_used  >= 0),
    CHECK (vcpu_used <= vcpu_total AND ram_used <= ram_total AND hdd_used <= hdd_total)
);
CREATE TABLE department_resources (
    department_id INT PRIMARY KEY,
    vcpu          DECIMAL(22,10) NOT NULL,
    ram_gb        DECIMAL(22,10) NOT NULL,
    hdd_gb        DECIMAL(22,10) NOT NULL,
    cost_month    DECIMAL(20,8) NOT NULL,
    FOREIGN KEY (department_id) REFERENCES departments(id)
);
CREATE TABLE department_services (
    department_id INT PRIMARY KEY,
    neuro_users   INT NOT NULL DEFAULT 0,
    waf_services  INT NOT NULL DEFAULT 0,
    FOREIGN KEY (department_id) REFERENCES departments(id)
);
CREATE TABLE requests (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    number        VARCHAR(30) NOT NULL UNIQUE,
    author_id     INT NOT NULL,
    department_id INT NOT NULL,
    status        VARCHAR(30) NOT NULL,
    current_step  INT NULL,
    planning_year INT NOT NULL DEFAULT 2027,
    budget_number VARCHAR(50) NULL,
    justification TEXT NOT NULL,
    period_months INT NULL,
    total_cost    DECIMAL(16,2) NULL,
    over_limit    BOOLEAN NULL,
    executor_id   INT NULL,
    created_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    closed_at     DATETIME NULL,
 source_type TEXT NOT NULL DEFAULT 'app',
 need_type TEXT NULL,
 contact VARCHAR(255) NULL,
 version_no INT NOT NULL DEFAULT 0,
 submitted_at DATETIME(6) NULL,
 budget_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
 approved_at DATETIME(6) NULL,
    FOREIGN KEY (author_id)     REFERENCES users(id),
    FOREIGN KEY (department_id) REFERENCES departments(id),
    FOREIGN KEY (status)        REFERENCES request_statuses(code),
    FOREIGN KEY (current_step)  REFERENCES approval_route(step_order),
    FOREIGN KEY (executor_id)   REFERENCES users(id),
    CHECK (period_months BETWEEN 1 AND 12)
,
 CHECK(version_no>=0));
CREATE INDEX ix_requests_status ON requests(status);
CREATE INDEX ix_requests_dept   ON requests(department_id);
CREATE TABLE request_items (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    request_id  INT NOT NULL,
    category    VARCHAR(20) NOT NULL,
    name        VARCHAR(200) NOT NULL,
    qty         INT NULL,
    pool_id     INT NULL,
    vcpu        DECIMAL(22,10) NULL,
    ram_gb      DECIMAL(22,10) NULL,
    hdd_gb      DECIMAL(22,10) NULL,
    quarter     INT NULL,
    employees   VARCHAR(500) NULL,
    unit_price  DECIMAL(14,4) NULL,
    is_domestic BOOLEAN NULL,
    reason      TEXT NOT NULL,
    item_cost   DECIMAL(16,2) NULL,
 start_date DATE NULL,
 end_date DATE NULL,
 tokens_per_employee_day BIGINT NULL,
 expected_effect TEXT NULL,
 quantity_basis TEXT NOT NULL DEFAULT 'unknown',
 cost_month DECIMAL(16,2) NULL,
 target_allocation_id BIGINT NULL,
 review_state TEXT NOT NULL DEFAULT 'pending',
 budget_owner_department_id INT NULL,
    FOREIGN KEY (request_id) REFERENCES requests(id) ON DELETE CASCADE,
    FOREIGN KEY (pool_id)    REFERENCES resource_pools(id),
    CHECK (category IN ('equipment','virtualization','software','neuro','waf','llm','vipnet')),
    CHECK (qty IS NULL OR qty >= 0),
    CHECK (category IN ('virtualization','vipnet') OR qty IS NOT NULL),
    CHECK (quarter IS NULL OR quarter BETWEEN 1 AND 4),
    CHECK (vcpu   IS NULL OR vcpu   >= 0),
    CHECK (ram_gb IS NULL OR ram_gb >= 0),
    CHECK (hdd_gb IS NULL OR hdd_gb >= 0),
    CHECK (unit_price IS NULL OR unit_price >= 0),
    CHECK (category <> 'virtualization'
           OR (vcpu IS NOT NULL AND ram_gb IS NOT NULL AND hdd_gb IS NOT NULL AND pool_id IS NOT NULL))
,
 FOREIGN KEY(target_allocation_id) REFERENCES resource_allocations(id),
 FOREIGN KEY(budget_owner_department_id) REFERENCES departments(id));
CREATE TABLE resource_reservations (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    request_id  INT NOT NULL,
    pool_id     INT NOT NULL,
    vcpu        DECIMAL(22,10) NOT NULL DEFAULT 0,
    ram_gb      DECIMAL(22,10) NOT NULL DEFAULT 0,
    hdd_gb      DECIMAL(22,10) NOT NULL DEFAULT 0,
    released_at DATETIME NULL,
 funding_source TEXT NOT NULL DEFAULT 'department',
 version_no INT NULL,
 item_id INT NULL,
    FOREIGN KEY (request_id) REFERENCES requests(id),
    FOREIGN KEY (pool_id)    REFERENCES resource_pools(id),
    CHECK (vcpu >= 0 AND ram_gb >= 0 AND hdd_gb >= 0)
,
 FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 FOREIGN KEY(item_id) REFERENCES request_items(id));
CREATE TABLE request_history (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    request_id  INT NOT NULL,
    actor_id    INT NULL,
    action      VARCHAR(30) NOT NULL,
    from_status VARCHAR(30) NULL,
    to_status   VARCHAR(30) NULL,
    step_order  INT NULL,
    comment     TEXT NULL,
    changes     JSON NULL,
    created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
 version_no INT NOT NULL DEFAULT 0,
 actor_kind TEXT NOT NULL DEFAULT 'user',
 transition_code VARCHAR(4) NULL,
    FOREIGN KEY (request_id)  REFERENCES requests(id),
    FOREIGN KEY (actor_id)    REFERENCES users(id),
    FOREIGN KEY (from_status) REFERENCES request_statuses(code),
    FOREIGN KEY (to_status)   REFERENCES request_statuses(code)
,
 CHECK((actor_kind='system' AND actor_id IS NULL) OR (actor_kind='user' AND actor_id IS NOT NULL)),
 FOREIGN KEY(transition_code) REFERENCES workflow_transitions(code));
CREATE INDEX ix_history_request ON request_history(request_id, created_at);
INSERT INTO roles VALUES
('INI', 'Инициатор'),
('MGR', 'Руководитель ПЦ'),
('OWN', 'Владелец ресурса'),
('DIR', 'ИТ-директор'),
('APR', 'Утверждающий'),
('EXE', 'Исполнитель'),
('ADM', 'Администратор'),
('BI', 'Аналитик');
INSERT INTO request_statuses VALUES
('S01', 'Черновик'),
('S02', 'На согласовании руководителя ПЦ'),
('S03', 'На согласовании владельца ресурса'),
('S04', 'В очереди FIFO'),
('S05', 'На согласовании резерва'),
('S06', 'На утверждении'),
('S07', 'На доработке'),
('S08', 'Отклонена'),
('S09', 'Утверждена'),
('S10', 'В исполнении'),
('S11', 'Исполнена'),
('S12', 'Закрыта');
INSERT INTO approval_route VALUES (1,'MGR','Обоснование'),(2,'OWN','Допустимость'),(3,'DIR','Резерв (условно)'),(4,'APR','Утверждение');
INSERT INTO departments(id,name) VALUES
 (1,'Администрация'),(2,'Финансовый департамент'),(3,'Департамент проектного управления'),
 (4,'Дирекция заказных разработок'),(5,'Дирекция ИТ'),(6,'Дирекция маркетинга'),
 (7,'Дирекция по управлению персоналом'),(8,'Юридический департамент'),
 (9,'Коммерческая дирекция'),(10,'Служба безопасности');
INSERT INTO tariffs(resource,price,period,valid_from) VALUES
 ('vcpu',15.342,'month','2027-01-01'),
 ('ram_gb',119.131,'month','2027-01-01'),
 ('hdd_gb',22.905,'month','2027-01-01'),
 ('neuro_license',1500,'year','2027-01-01'),
 ('waf_service',1000,'year','2027-01-01');
INSERT INTO department_resources (department_id,vcpu,ram_gb,hdd_gb,cost_month) VALUES
(1,472,1156,28069,108809.64900000006),
(2,24,42,490,2489.008),
(3,239,440,13359,49835.176),
(4,4,16,150,785.522),
(5,4657,8527,125268,577570.3350000005),
(6,993,2664,81961,299904.2560000001),
(7,1771.7333333333333,6134.466666666667,250496.6666666667,844918.2827911107),
(8,530,2415,65966,243330.5032499999),
(9,339,1296,33598,121200.44199999997),
(10,522.5333333333333,1549.4666666666667,36097.333333333336,125518.53210333329);
INSERT INTO department_services (department_id,neuro_users,waf_services) VALUES
(1,4,3),
(2,3,1),
(3,13,1),
(4,60,22),
(5,30,2),
(6,42,1),
(7,34,3),
(8,79,5),
(9,18,3),
(10,31,3);
INSERT INTO resource_pools(name,vcpu_total,ram_total,hdd_total,vcpu_used,ram_used,hdd_used)
SELECT 'Основной ПЦ',10000,26000,700000,SUM(vcpu),SUM(ram_gb),SUM(hdd_gb) FROM department_resources;
INSERT INTO users(login,password_hash,full_name,role_code,department_id,is_active) VALUES
('requester','pbkdf2_sha256$600000$0b556e651e64a3264ebef6263f272186$0b261ed9fcd10f683cc2a899d606a47de4322d9bbdb5ab03bf9cd1ddb88655bf','Демо: INI','INI',4,TRUE),
('head','pbkdf2_sha256$600000$766f5234080042d7b39a55df23cc48f1$ac4a8f9f177a69672210d3bc9c1dc345023d1f4edd2f9abca6f49ac211306a18','Демо: MGR','MGR',4,TRUE),
('owner','pbkdf2_sha256$600000$e723da24055210786d67b4bd9e237444$248c9e12fa1678a576cb0f93530ec6f4a36b156237a9ca260d5260475b85308d','Демо: OWN','OWN',5,TRUE),
('director','pbkdf2_sha256$600000$ca022a2eb2798729d6d03285edfe788f$e78db83f38a5d828a9949b03f19289de498478638e1a582f9a28c8c8279012fe','Демо: DIR','DIR',5,TRUE),
('approver','pbkdf2_sha256$600000$99633dcb6fd8df06f75d9dc045aef034$1a5776b33c8ed6f948d460833b20c92636d598222fdbcec0399e081d63e4b944','Демо: APR','APR',5,TRUE),
('executor','pbkdf2_sha256$600000$f323dabc0b37b2e7e13f91710e25dd04$8c7b6ce3c822ddaf1dc7cf30c06de5a1c7e8b72ce843e8c9863e0912cb6b69f7','Демо: EXE','EXE',5,TRUE),
('admin','pbkdf2_sha256$600000$0dd8a0a4f3523b52a3368f2184bdcd66$b8d01e695dd8ba4076602413b99957791884935f912c31e46da6da634bedd660','Демо: ADM','ADM',NULL,TRUE),
('bi','pbkdf2_sha256$600000$d5140867f8dea9e3f8a0dfe6af63f964$8d1984ef7e977e6c24a9f087efd57ebcc3ba1549a6772d9f760c4e7977225edd','Демо: BI','BI',NULL,TRUE);
UPDATE resource_pools SET is_demo=TRUE WHERE name='Основной ПЦ';
CREATE TABLE import_batches (id INTEGER PRIMARY KEY AUTOINCREMENT, file_name VARCHAR(255) NOT NULL, file_sha256 CHAR(64) NOT NULL UNIQUE, imported_at DATETIME DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE imported_needs (
 id INTEGER PRIMARY KEY AUTOINCREMENT, batch_id BIGINT NOT NULL, department_id INT NOT NULL, planning_year INT NOT NULL,
 category VARCHAR(30) NOT NULL, name VARCHAR(200) NOT NULL, qty DECIMAL(22,10) NULL, vcpu DECIMAL(22,10) NULL, ram_gb DECIMAL(22,10) NULL, hdd_gb DECIMAL(22,10) NULL,
 employees TEXT NULL, quarter INT NULL, reason TEXT NULL, unit_price DECIMAL(16,4) NULL, reported_cost DECIMAL(16,2) NULL, tokens_per_employee_day BIGINT NULL, expected_effect TEXT NULL, budget_number VARCHAR(50) NULL,
 source_sheet VARCHAR(100) NOT NULL, source_cell VARCHAR(30) NOT NULL, UNIQUE(batch_id,source_sheet,source_cell),
 FOREIGN KEY(batch_id) REFERENCES import_batches(id), FOREIGN KEY(department_id) REFERENCES departments(id));
CREATE TABLE resource_snapshots (
 id INTEGER PRIMARY KEY AUTOINCREMENT, department_id INT NOT NULL, observed_at DATETIME NULL, recorded_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP, batch_id BIGINT NULL,
 vcpu DECIMAL(22,10), ram_gb DECIMAL(22,10), hdd_gb DECIMAL(22,10), vm_cost_month DECIMAL(20,8), waf_services INT, waf_cost_year DECIMAL(16,2), neuro_users INT,
 source_type TEXT NOT NULL, FOREIGN KEY(department_id) REFERENCES departments(id), FOREIGN KEY(batch_id) REFERENCES import_batches(id), UNIQUE(batch_id,department_id));
CREATE TABLE item_tariff_snapshots (item_id INT NOT NULL, tariff_id INT NOT NULL, price DECIMAL(14,4) NOT NULL, period VARCHAR(10) NOT NULL,
 is_confirmed BOOLEAN NOT NULL DEFAULT FALSE, PRIMARY KEY(item_id,tariff_id), FOREIGN KEY(item_id) REFERENCES request_items(id), FOREIGN KEY(tariff_id) REFERENCES tariffs(id));
CREATE TABLE item_approvals (item_id INT PRIMARY KEY, approved_qty DECIMAL(22,10) NULL, approved_vcpu DECIMAL(22,10) NULL, approved_ram_gb DECIMAL(22,10) NULL, approved_hdd_gb DECIMAL(22,10) NULL, approved_cost DECIMAL(16,2) NULL, approved_at DATETIME NOT NULL, FOREIGN KEY(item_id) REFERENCES request_items(id));
CREATE TABLE fulfillment_events (id INTEGER PRIMARY KEY AUTOINCREMENT, item_id INT NOT NULL, external_key VARCHAR(100) NOT NULL UNIQUE, event_type TEXT NOT NULL, occurred_at DATETIME NOT NULL, qty DECIMAL(22,10) NULL, vcpu DECIMAL(22,10) NULL, ram_gb DECIMAL(22,10) NULL, hdd_gb DECIMAL(22,10) NULL, actual_cost DECIMAL(16,2) NULL, source_type TEXT NOT NULL,
 actor_id INT NULL,
 allocation_id BIGINT NULL, FOREIGN KEY(item_id) REFERENCES request_items(id),
 FOREIGN KEY(actor_id) REFERENCES users(id),
 FOREIGN KEY(allocation_id) REFERENCES resource_allocations(id));
INSERT INTO import_batches (id,file_name,file_sha256) VALUES
(1,'Nexora_Опросный_лист.xlsx','d78a2f79e12a2a4fbf651527d14f0021bba9b3c3d51393343c22284f039af1c0');
INSERT INTO imported_needs (batch_id,department_id,planning_year,category,name,qty,vcpu,ram_gb,hdd_gb,employees,quarter,reason,unit_price,reported_cost,tokens_per_employee_day,expected_effect,budget_number,source_sheet,source_cell) VALUES
(1,4,2027,'equipment','Ноутбук',3,NULL,NULL,NULL,'Иванов, Петров, Сидоров',1,'Нужен новый Макбук',NULL,NULL,NULL,NULL,NULL,'1.Сбор потребностей','A9:E9'),
(1,4,2027,'equipment','Монитор',3,NULL,NULL,NULL,'Иванов, Петров, Сидоров',1,'второй монитор, для оптимизации работы',NULL,NULL,NULL,NULL,NULL,'1.Сбор потребностей','A11:E11'),
(1,4,2027,'software','Figma (Editor)',2,NULL,NULL,NULL,'Иванов, Петров',1,'Основной рабочий инструмент',NULL,NULL,NULL,NULL,NULL,'1.Сбор потребностей','A18:E18'),
(1,4,2027,'virtualization','Виртуальные мощности',NULL,150,16,4,NULL,NULL,'Надо для проекта',NULL,NULL,NULL,NULL,NULL,'1.Сбор потребностей','G9:J9'),
(1,4,2027,'neuro','Нейрошлюз',20,NULL,NULL,NULL,NULL,NULL,NULL,1500,30000,NULL,NULL,NULL,'1.Сбор потребностей','G18:J18'),
(1,4,2027,'waf','WAF',2,NULL,NULL,NULL,NULL,NULL,NULL,1000,2000,NULL,NULL,NULL,'1.Сбор потребностей','A24:D24'),
(1,4,2027,'llm','Локальные LLM',6,NULL,NULL,NULL,NULL,NULL,'написание ИИшкой автотестов, тест-кейсов по коду, разработка 
печатных форм, поиск дефектов по коду, поиск информации логики работы ',NULL,NULL,2000000,'сложно оценить, 
нужно пробовать использовать ',NULL,'1.Сбор потребностей','G24:J24'),
(1,1,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A3:C3'),
(1,2,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A4:C4'),
(1,3,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A5:C5'),
(1,10,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A6:C6'),
(1,4,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A7:C7'),
(1,5,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A8:C8'),
(1,6,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A9:C9'),
(1,7,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A10:C10'),
(1,8,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A11:C11'),
(1,9,2027,'vipnet','VipNet',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,264851,NULL,NULL,NULL,'2.VipNet','A12:C12');
INSERT INTO resource_snapshots (department_id,batch_id,vcpu,ram_gb,hdd_gb,vm_cost_month,waf_services,waf_cost_year,neuro_users,source_type) VALUES
(1,1,472,1156,28069,108809.64900000006,3,3000,4,'excel'),
(2,1,24,42,490,2489.008,1,1000,3,'excel'),
(3,1,239,440,13359,49835.176,1,1000,13,'excel'),
(4,1,4,16,150,785.522,22,22000,60,'excel'),
(5,1,4657,8527,125268,577570.3350000005,2,2000,30,'excel'),
(6,1,993,2664,81961,299904.2560000001,1,1000,42,'excel'),
(7,1,1771.7333333333333,6134.466666666667,250496.6666666667,844918.2827911107,3,3000,34,'excel'),
(8,1,530,2415,65966,243330.5032499999,5,5000,79,'excel'),
(9,1,339,1296,33598,121200.44199999997,3,3000,18,'excel'),
(10,1,522.5333333333333,1549.4666666666667,36097.333333333336,125518.53210333329,3,3000,31,'excel');
CREATE VIEW v_bi_plan_fact AS
SELECT i.id AS item_id,r.id AS request_id,r.number,r.planning_year,r.status,r.source_type,d.name AS department_name,i.category,i.name,i.qty AS requested_qty,i.item_cost AS requested_cost,a.approved_qty,a.approved_cost,f.actual_cost,f.allocated_qty,f.released_qty,
 CASE WHEN a.approved_cost IS NOT NULL AND f.actual_cost IS NOT NULL THEN f.actual_cost-a.approved_cost END AS cost_variance
FROM request_items i JOIN requests r ON r.id=i.request_id JOIN departments d ON d.id=r.department_id LEFT JOIN item_approvals a ON a.item_id=i.id
LEFT JOIN (SELECT item_id,SUM(actual_cost) AS actual_cost,SUM(CASE WHEN event_type='allocate' THEN qty END) AS allocated_qty,SUM(CASE WHEN event_type='release' THEN qty END) AS released_qty FROM fulfillment_events fe WHERE EXISTS (SELECT 1 FROM request_items xi JOIN requests xr ON xr.id=xi.request_id WHERE xi.id=fe.item_id AND ((xr.source_type='demo' AND fe.source_type='demo') OR (xr.source_type<>'demo' AND fe.source_type<>'demo'))) GROUP BY item_id) f ON f.item_id=i.id;
CREATE VIEW v_bi_status_history AS SELECT h.*,r.number,r.department_id,r.planning_year FROM request_history h JOIN requests r ON r.id=h.request_id;
CREATE VIEW v_pool_available AS SELECT p.id,p.name,p.is_demo,p.vcpu_total-p.vcpu_used-COALESCE(x.vcpu,0) AS vcpu_free,p.ram_total-p.ram_used-COALESCE(x.ram_gb,0) AS ram_free,p.hdd_total-p.hdd_used-COALESCE(x.hdd_gb,0) AS hdd_free FROM resource_pools p LEFT JOIN (SELECT pool_id,SUM(vcpu) vcpu,SUM(ram_gb) ram_gb,SUM(hdd_gb) hdd_gb FROM resource_reservations WHERE released_at IS NULL GROUP BY pool_id) x ON x.pool_id=p.id;
CREATE TABLE department_limits (
    pool_id INT NOT NULL,
    department_id INT NOT NULL,
    vcpu_limit DECIMAL(22,10) NOT NULL,
    ram_limit DECIMAL(22,10) NOT NULL,
    hdd_limit DECIMAL(22,10) NOT NULL,
    is_demo BOOLEAN NOT NULL DEFAULT FALSE,
 fund_vcpu_used DECIMAL(22,10) NOT NULL DEFAULT 0,
 fund_ram_used DECIMAL(22,10) NOT NULL DEFAULT 0,
 fund_hdd_used DECIMAL(22,10) NOT NULL DEFAULT 0,
    PRIMARY KEY (pool_id,department_id),
    FOREIGN KEY (pool_id) REFERENCES resource_pools(id),
    FOREIGN KEY (department_id) REFERENCES departments(id),
    CHECK (vcpu_limit>=0 AND ram_limit>=0 AND hdd_limit>=0)
);
CREATE TABLE resource_help_fund (
    pool_id INT PRIMARY KEY,
    vcpu_limit DECIMAL(22,10) NOT NULL,
    ram_limit DECIMAL(22,10) NOT NULL,
    hdd_limit DECIMAL(22,10) NOT NULL,
    vcpu_used DECIMAL(22,10) NOT NULL DEFAULT 0,
    ram_used DECIMAL(22,10) NOT NULL DEFAULT 0,
    hdd_used DECIMAL(22,10) NOT NULL DEFAULT 0,
    is_demo BOOLEAN NOT NULL DEFAULT FALSE,
    FOREIGN KEY (pool_id) REFERENCES resource_pools(id),
    CHECK (vcpu_used BETWEEN 0 AND vcpu_limit AND ram_used BETWEEN 0 AND ram_limit AND hdd_used BETWEEN 0 AND hdd_limit)
);
INSERT INTO department_limits (pool_id,department_id,vcpu_limit,ram_limit,hdd_limit,is_demo)
SELECT p.id,d.department_id,d.vcpu+20,d.ram_gb+80,d.hdd_gb+3000,TRUE
FROM department_resources d CROSS JOIN resource_pools p WHERE p.name='Основной ПЦ';
INSERT INTO resource_help_fund (pool_id,vcpu_limit,ram_limit,hdd_limit,is_demo)
SELECT p.id,p.vcpu_total-SUM(l.vcpu_limit),p.ram_total-SUM(l.ram_limit),p.hdd_total-SUM(l.hdd_limit),TRUE
FROM resource_pools p JOIN department_limits l ON l.pool_id=p.id
GROUP BY p.id,p.vcpu_total,p.ram_total,p.hdd_total;
CREATE VIEW v_department_available AS
SELECT l.pool_id,l.department_id,d.name AS department_name,l.is_demo,
 l.vcpu_limit-r.vcpu+l.fund_vcpu_used-COALESCE(b.vcpu,0) AS vcpu_free,
 l.ram_limit-r.ram_gb+l.fund_ram_used-COALESCE(b.ram_gb,0) AS ram_free,
 l.hdd_limit-r.hdd_gb+l.fund_hdd_used-COALESCE(b.hdd_gb,0) AS hdd_free
FROM department_limits l JOIN departments d ON d.id=l.department_id
JOIN department_resources r ON r.department_id=l.department_id
LEFT JOIN (SELECT q.department_id,b.pool_id,SUM(b.vcpu) vcpu,SUM(b.ram_gb) ram_gb,SUM(b.hdd_gb) hdd_gb
 FROM resource_reservations b JOIN requests q ON q.id=b.request_id
 WHERE b.released_at IS NULL AND b.funding_source='department' GROUP BY q.department_id,b.pool_id) b
ON b.pool_id=l.pool_id AND b.department_id=l.department_id;
CREATE VIEW v_help_fund_available AS
SELECT f.pool_id,f.is_demo,f.vcpu_limit-f.vcpu_used-COALESCE(b.vcpu,0) AS vcpu_free,
 f.ram_limit-f.ram_used-COALESCE(b.ram_gb,0) AS ram_free,
 f.hdd_limit-f.hdd_used-COALESCE(b.hdd_gb,0) AS hdd_free
FROM resource_help_fund f LEFT JOIN
(SELECT pool_id,SUM(vcpu) vcpu,SUM(ram_gb) ram_gb,SUM(hdd_gb) hdd_gb FROM resource_reservations
 WHERE released_at IS NULL AND funding_source='help_fund' GROUP BY pool_id) b ON b.pool_id=f.pool_id;
CREATE VIEW v_import_tariffs AS
SELECT MAX(CASE WHEN resource='vcpu' THEN price END) AS tc,
 MAX(CASE WHEN resource='ram_gb' THEN price END) AS tr,
 MAX(CASE WHEN resource='hdd_gb' THEN price END) AS th,
 MAX(CASE WHEN resource='waf_service' THEN price END) AS tw,
 MAX(CASE WHEN resource='neuro_license' THEN price END) AS tn
FROM tariffs WHERE valid_from='2027-01-01';
DROP VIEW IF EXISTS v_bi_imported_needs;
CREATE VIEW v_bi_imported_needs AS
SELECT n.*,d.name AS department_name,
 CASE WHEN n.category='virtualization' THEN ROUND(n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th,2) END AS calculated_month,
 CASE WHEN n.category='virtualization' THEN ROUND((n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th)*12,2)
 WHEN n.category='neuro' THEN n.qty*t.tn WHEN n.category='waf' THEN n.qty*t.tw END AS calculated_full_year,
 CASE WHEN n.category='llm' THEN n.qty*n.tokens_per_employee_day END AS tokens_day_total,
 CASE WHEN n.category='virtualization' THEN ROUND((n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th)*12,2) WHEN n.category='vipnet' THEN n.reported_cost WHEN n.category='neuro' THEN n.qty*t.tn WHEN n.category='waf' THEN n.qty*t.tw END AS known_budget_cost,
 CASE WHEN n.category IN ('neuro','waf') THEN 'total' WHEN n.category='virtualization' THEN 'additional' ELSE 'unknown' END AS quantity_basis
FROM imported_needs n JOIN departments d ON d.id=n.department_id CROSS JOIN v_import_tariffs t;
DROP VIEW IF EXISTS v_bi_resource_snapshots;
CREATE VIEW v_bi_resource_snapshots AS
SELECT s.*,d.name AS department_name,
 s.vcpu*t.tc+s.ram_gb*t.tr+s.hdd_gb*t.th AS calculated_vm_month,
 (s.vcpu*t.tc+s.ram_gb*t.tr+s.hdd_gb*t.th)*12 AS calculated_vm_year,
 s.neuro_users*t.tn AS estimated_neuro_year
FROM resource_snapshots s JOIN departments d ON d.id=s.department_id CROSS JOIN v_import_tariffs t;
CREATE VIEW v_bi_snapshot_totals AS
SELECT batch_id,SUM(vcpu) AS vcpu,SUM(ram_gb) AS ram_gb,SUM(hdd_gb) AS hdd_gb,
 ROUND(SUM(vm_cost_month),2) AS original_vm_month,
 ROUND(SUM(calculated_vm_month),2) AS calculated_vm_month,
 ROUND(SUM(calculated_vm_year),2) AS calculated_vm_year,
 SUM(waf_services) AS waf_count,SUM(waf_cost_year) AS waf_year,
 SUM(neuro_users) AS neuro_count,SUM(estimated_neuro_year) AS estimated_neuro_year
FROM v_bi_resource_snapshots WHERE batch_id IS NOT NULL GROUP BY batch_id;
CREATE VIEW v_bi_import_totals AS
SELECT batch_id,category,COUNT(*) AS positions,SUM(known_budget_cost) AS known_budget_cost,
 SUM(CASE WHEN known_budget_cost IS NULL THEN 1 ELSE 0 END) AS missing_budget_positions,
 SUM(tokens_day_total) AS tokens_day_total
FROM v_bi_imported_needs GROUP BY batch_id,category;
CREATE VIEW v_bi_current_resources AS
SELECT d.id AS department_id,d.name AS department_name,r.vcpu,r.ram_gb,r.hdd_gb,r.cost_month AS original_cost_month,
 s.waf_services,s.neuro_users
FROM departments d LEFT JOIN department_resources r ON r.department_id=d.id
LEFT JOIN department_services s ON s.department_id=d.id;
CREATE VIEW v_bi_vm_plan_fact AS
SELECT i.id AS item_id,r.number,r.department_id,r.status,r.source_type,i.vcpu AS requested_vcpu,i.ram_gb AS requested_ram,i.hdd_gb AS requested_hdd,
 a.approved_vcpu,a.approved_ram_gb,a.approved_hdd_gb,
 f.net_vcpu,f.net_ram,f.net_hdd,i.item_cost AS requested_cost,a.approved_cost,f.actual_cost
FROM request_items i JOIN requests r ON r.id=i.request_id LEFT JOIN item_approvals a ON a.item_id=i.id
LEFT JOIN (SELECT item_id,SUM(CASE WHEN event_type='allocate' THEN vcpu WHEN event_type='release' THEN -vcpu END) net_vcpu,
 SUM(CASE WHEN event_type='allocate' THEN ram_gb WHEN event_type='release' THEN -ram_gb END) net_ram,
 SUM(CASE WHEN event_type='allocate' THEN hdd_gb WHEN event_type='release' THEN -hdd_gb END) net_hdd,
 SUM(actual_cost) actual_cost FROM fulfillment_events fe WHERE EXISTS (SELECT 1 FROM request_items xi JOIN requests xr ON xr.id=xi.request_id WHERE xi.id=fe.item_id AND ((xr.source_type='demo' AND fe.source_type='demo') OR (xr.source_type<>'demo' AND fe.source_type<>'demo'))) GROUP BY item_id) f ON f.item_id=i.id
WHERE i.category='virtualization';
CREATE TABLE user_roles (
 user_id INT NOT NULL, role_code VARCHAR(30) NOT NULL,
 PRIMARY KEY(user_id,role_code), FOREIGN KEY(user_id) REFERENCES users(id), FOREIGN KEY(role_code) REFERENCES roles(code));
INSERT INTO user_roles SELECT id,role_code FROM users;
CREATE TABLE bi_department_scope (
 user_id INT NOT NULL, department_id INT NOT NULL, PRIMARY KEY(user_id,department_id),
 FOREIGN KEY(user_id) REFERENCES users(id), FOREIGN KEY(department_id) REFERENCES departments(id));
INSERT INTO bi_department_scope SELECT u.id,d.id FROM users u CROSS JOIN departments d WHERE u.role_code='BI';
CREATE TABLE workflow_transitions (
 code VARCHAR(4) PRIMARY KEY, from_status VARCHAR(30) NOT NULL, to_status VARCHAR(30) NOT NULL,
 actor_role VARCHAR(30) NULL, reason_required BOOLEAN NOT NULL DEFAULT FALSE,
 FOREIGN KEY(from_status) REFERENCES request_statuses(code), FOREIGN KEY(to_status) REFERENCES request_statuses(code), FOREIGN KEY(actor_role) REFERENCES roles(code));
INSERT INTO workflow_transitions VALUES
('T01','S01','S02','INI',FALSE),('T02','S02','S03','MGR',FALSE),
('T03','S03','S04','OWN',FALSE),('T04','S03','S06','OWN',FALSE),
('T05','S04','S05',NULL,FALSE),('T06','S04','S06',NULL,FALSE),
('T07','S05','S06','DIR',FALSE),('T08','S06','S09','APR',FALSE),
('T09','S09','S10','EXE',FALSE),('T10','S10','S11','EXE',FALSE),
('T11','S11','S12','EXE',FALSE),('T12','S07','S02','INI',FALSE),
('T13','S02','S07','MGR',TRUE),('T14','S02','S08','MGR',TRUE),
('T15','S03','S07','OWN',TRUE),('T16','S03','S08','OWN',TRUE),
('T17','S04','S07',NULL,TRUE),('T18','S05','S07','DIR',TRUE),
('T19','S05','S08','DIR',TRUE),('T20','S06','S07','APR',TRUE),('T21','S06','S08','APR',TRUE);
CREATE TABLE request_versions (
 request_id INT NOT NULL, version_no INT NOT NULL, submitted_at DATETIME(6) NOT NULL,
 submitted_by INT NOT NULL, snapshot JSON NOT NULL, PRIMARY KEY(request_id,version_no),
 FOREIGN KEY(request_id) REFERENCES requests(id), FOREIGN KEY(submitted_by) REFERENCES users(id), CHECK(version_no>0));
CREATE TABLE request_assignments (
 request_id INT NOT NULL, version_no INT NOT NULL, role_code VARCHAR(30) NOT NULL, user_id INT NOT NULL,
 assigned_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(request_id,version_no,role_code,user_id),
 FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 FOREIGN KEY(user_id,role_code) REFERENCES user_roles(user_id,role_code));
CREATE TABLE resource_owner_assignments (
 category VARCHAR(20) NOT NULL, user_id INT NOT NULL, PRIMARY KEY(category,user_id), FOREIGN KEY(user_id) REFERENCES users(id));
INSERT INTO resource_owner_assignments SELECT c.category,u.id FROM users u CROSS JOIN
 (SELECT 'equipment' category UNION ALL SELECT 'software' UNION ALL SELECT 'virtualization' UNION ALL SELECT 'neuro' UNION ALL SELECT 'waf' UNION ALL SELECT 'llm' UNION ALL SELECT 'vipnet') c WHERE u.role_code='OWN';
CREATE TABLE fund_permissions (
 request_id INT NOT NULL, version_no INT NOT NULL, pool_id INT NOT NULL, director_id INT NOT NULL,
 allowed_vcpu DECIMAL(22,10) NOT NULL, allowed_ram DECIMAL(22,10) NOT NULL, allowed_hdd DECIMAL(22,10) NOT NULL,
 decided_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(request_id,version_no,pool_id), FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 FOREIGN KEY(pool_id) REFERENCES resource_help_fund(pool_id), FOREIGN KEY(director_id) REFERENCES users(id),
 CHECK(allowed_vcpu>=0 AND allowed_ram>=0 AND allowed_hdd>=0));
CREATE TABLE resource_allocations (
 id INTEGER PRIMARY KEY AUTOINCREMENT, department_id INT NOT NULL, pool_id INT NOT NULL,
 item_id INT NULL, reservation_id INT NULL, funding_source TEXT NOT NULL,
 vcpu DECIMAL(22,10) NOT NULL, ram_gb DECIMAL(22,10) NOT NULL, hdd_gb DECIMAL(22,10) NOT NULL,
 released_vcpu DECIMAL(22,10) NOT NULL DEFAULT 0, released_ram DECIMAL(22,10) NOT NULL DEFAULT 0, released_hdd DECIMAL(22,10) NOT NULL DEFAULT 0,
 allocated_at DATETIME(6) NULL, source_type TEXT NOT NULL,
 FOREIGN KEY(department_id) REFERENCES departments(id), FOREIGN KEY(pool_id) REFERENCES resource_pools(id),
 FOREIGN KEY(item_id) REFERENCES request_items(id), FOREIGN KEY(reservation_id) REFERENCES resource_reservations(id),
 CHECK(released_vcpu BETWEEN 0 AND vcpu AND released_ram BETWEEN 0 AND ram_gb AND released_hdd BETWEEN 0 AND hdd_gb));
INSERT INTO resource_allocations(department_id,pool_id,funding_source,vcpu,ram_gb,hdd_gb,source_type)
SELECT d.department_id,p.id,'unknown',d.vcpu,d.ram_gb,d.hdd_gb,'excel' FROM department_resources d CROSS JOIN resource_pools p;
CREATE TABLE data_quality_issues (
 id INTEGER PRIMARY KEY AUTOINCREMENT, batch_id BIGINT NOT NULL, source_ref VARCHAR(150) NOT NULL,
 original_value VARCHAR(255) NULL, working_value VARCHAR(255) NULL, explanation TEXT NOT NULL,
 resolution TEXT NOT NULL, FOREIGN KEY(batch_id) REFERENCES import_batches(id));
INSERT INTO data_quality_issues(batch_id,source_ref,original_value,working_value,explanation,resolution) VALUES
(1,'WAF: количество','67','44','Сумма строк по подразделениям','corrected'),
(1,'WAF: тариф','10000','1000','Рабочий тариф за год, не подтверждён ментором','review_required'),
(1,'Нейрошлюз: количество','320','314','Сумма строк по подразделениям','corrected'),
(1,'Нейрошлюз: тариф','7500','1500','Рабочий тариф за год, не подтверждён ментором','review_required'),
(1,'ВМ: стоимость','Исходная стоимость','Пересчёт по тарифам','Различие не считать подтверждённым бюджетом','review_required'),
(1,'ВМ: новая потребность','150/16/4','150/16/4','Проверить подозрительные объёмы','review_required'),
(1,'WAF / Нейрошлюз','2/22; 20/60','2; 20','Общая потребность ниже текущего количества; требуется обоснование','review_required'),
(1,'Оборудование / ПО','MacBook; Figma',NULL,'Допустимость и цена требуют проверки владельцем','review_required');
CREATE VIEW v_fifo_candidates AS
SELECT DISTINCT r.id AS request_id,r.department_id,r.version_no,r.submitted_at,i.pool_id
FROM requests r JOIN request_items i ON i.request_id=r.id
WHERE r.status IN ('S02','S03','S04','S05','S06') AND r.submitted_at IS NOT NULL
AND i.category='virtualization' AND i.pool_id IS NOT NULL;
CREATE VIEW v_fifo_queue AS
SELECT c.*,ROW_NUMBER() OVER(PARTITION BY pool_id ORDER BY submitted_at,request_id) AS pool_order,
ROW_NUMBER() OVER(PARTITION BY pool_id,department_id ORDER BY submitted_at,request_id) AS department_order FROM v_fifo_candidates c;
CREATE VIEW v_bi_requests AS
SELECT r.id,r.department_id,r.planning_year,r.status,s.title AS status_title,r.source_type,r.version_no,r.submitted_at,r.closed_at,r.total_cost,r.budget_confirmed,
 (SELECT COUNT(*) FROM request_history h WHERE h.request_id=r.id AND h.to_status='S07' AND NOT(h.from_status IS h.to_status)) AS returns_count,
 CASE WHEN r.closed_at IS NOT NULL AND r.submitted_at IS NOT NULL THEN CAST((julianday(r.closed_at)-julianday(r.submitted_at))*1440 AS INTEGER) END AS last_cycle_minutes
FROM requests r JOIN request_statuses s ON s.code=r.status;
CREATE VIEW v_bi_pool_balance AS
SELECT p.*,a.vcpu_free,a.ram_free,a.hdd_free,
 p.vcpu_total-p.vcpu_used-a.vcpu_free AS vcpu_reserved,p.ram_total-p.ram_used-a.ram_free AS ram_reserved,p.hdd_total-p.hdd_used-a.hdd_free AS hdd_reserved
FROM resource_pools p JOIN v_pool_available a ON a.id=p.id;
CREATE VIEW v_bi_department_balance AS
SELECT l.*,r.vcpu AS vcpu_used,r.ram_gb AS ram_used,r.hdd_gb AS hdd_used,a.vcpu_free,a.ram_free,a.hdd_free,
 l.vcpu_limit-r.vcpu+l.fund_vcpu_used-a.vcpu_free AS vcpu_reserved,
 l.ram_limit-r.ram_gb+l.fund_ram_used-a.ram_free AS ram_reserved,
 l.hdd_limit-r.hdd_gb+l.fund_hdd_used-a.hdd_free AS hdd_reserved
FROM department_limits l JOIN department_resources r ON r.department_id=l.department_id JOIN v_department_available a ON a.pool_id=l.pool_id AND a.department_id=l.department_id;
CREATE VIEW v_bi_fund_balance AS
SELECT f.*,a.vcpu_free,a.ram_free,a.hdd_free,
 f.vcpu_limit-f.vcpu_used-a.vcpu_free AS vcpu_reserved,f.ram_limit-f.ram_used-a.ram_free AS ram_reserved,f.hdd_limit-f.hdd_used-a.hdd_free AS hdd_reserved
FROM resource_help_fund f JOIN v_help_fund_available a ON a.pool_id=f.pool_id;
CREATE VIEW v_bi_vm_deficit AS
SELECT i.id AS item_id,r.id AS request_id,r.department_id,r.status,r.source_type,i.pool_id,
 MAX(0,i.vcpu-b.vcpu_free) AS vcpu_deficit,MAX(0,i.ram_gb-b.ram_free) AS ram_deficit,MAX(0,i.hdd_gb-b.hdd_free) AS hdd_deficit
FROM request_items i JOIN requests r ON r.id=i.request_id LEFT JOIN v_department_available b ON b.pool_id=i.pool_id AND b.department_id=r.department_id
WHERE i.category='virtualization' AND r.need_type='new' AND r.status IN ('S01','S02','S03','S04','S05','S06','S07');
CREATE VIEW v_bi_import_budget AS
SELECT n.*,CASE WHEN category='virtualization' OR category IN ('neuro','waf','equipment','software','llm') THEN 'review_required' ELSE 'source_reported' END AS budget_review_state
FROM v_bi_imported_needs n;
UPDATE tariffs SET is_confirmed=TRUE, confirmation_note='Месячный тариф ВМ подтверждён ментором'
 WHERE resource IN ('vcpu','ram_gb','hdd_gb') AND valid_from='2027-01-01';
UPDATE tariffs SET confirmation_note='Рабочий тариф из инструкции; ментором не подтверждён'
 WHERE resource IN ('waf_service','neuro_license') AND valid_from='2027-01-01';
DROP VIEW IF EXISTS v_import_tariffs;
CREATE VIEW v_import_tariffs AS
SELECT MAX(CASE WHEN resource='vcpu' THEN price END) AS tc,
 MAX(CASE WHEN resource='ram_gb' THEN price END) AS tr,
 MAX(CASE WHEN resource='hdd_gb' THEN price END) AS th,
 MAX(CASE WHEN resource='waf_service' THEN price END) AS tw,
 MAX(CASE WHEN resource='neuro_license' THEN price END) AS tn,
 MAX(CASE WHEN resource='vcpu' THEN is_confirmed END) AS tc_confirmed,
 MAX(CASE WHEN resource='ram_gb' THEN is_confirmed END) AS tr_confirmed,
 MAX(CASE WHEN resource='hdd_gb' THEN is_confirmed END) AS th_confirmed,
 MAX(CASE WHEN resource='waf_service' THEN is_confirmed END) AS tw_confirmed,
 MAX(CASE WHEN resource='neuro_license' THEN is_confirmed END) AS tn_confirmed
FROM tariffs WHERE valid_from='2027-01-01';
DROP VIEW IF EXISTS v_bi_import_budget;
CREATE VIEW v_bi_import_budget AS
SELECT n.*, n.known_budget_cost AS estimated_annual_cost,
 CAST(NULL AS DECIMAL(16,2)) AS project_period_cost,
 CAST(NULL AS DECIMAL(16,2)) AS confirmed_cost,
 CAST(NULL AS DECIMAL(16,2)) AS approved_cost,
 CAST(NULL AS DECIMAL(16,2)) AS actual_cost,
 CASE WHEN n.category='virtualization' THEN t.tc_confirmed AND t.tr_confirmed AND t.th_confirmed
 WHEN n.category='neuro' THEN t.tn_confirmed WHEN n.category='waf' THEN t.tw_confirmed ELSE NULL END AS tariff_confirmed,
 CASE WHEN n.known_budget_cost IS NULL THEN 'unknown'
 WHEN n.category='vipnet' THEN 'source_reported' ELSE 'review_required' END AS budget_review_state
FROM v_bi_imported_needs n CROSS JOIN v_import_tariffs t;
CREATE VIEW v_item_tariff_state AS
SELECT s.item_id,
 MAX(CASE WHEN t.resource='vcpu' AND s.period='month' THEN s.price END) AS tc,
 MAX(CASE WHEN t.resource='ram_gb' AND s.period='month' THEN s.price END) AS tr,
 MAX(CASE WHEN t.resource='hdd_gb' AND s.period='month' THEN s.price END) AS th,
 MAX(CASE WHEN t.resource='neuro_license' AND s.period='year' THEN s.price END) AS tn,
 MAX(CASE WHEN t.resource='waf_service' AND s.period='year' THEN s.price END) AS tw,
 SUM(CASE WHEN t.resource='vcpu' AND s.period='month' AND s.is_confirmed=TRUE THEN 1 ELSE 0 END) AS cc,
 SUM(CASE WHEN t.resource='ram_gb' AND s.period='month' AND s.is_confirmed=TRUE THEN 1 ELSE 0 END) AS cr,
 SUM(CASE WHEN t.resource='hdd_gb' AND s.period='month' AND s.is_confirmed=TRUE THEN 1 ELSE 0 END) AS ch,
 SUM(CASE WHEN t.resource='neuro_license' AND s.period='year' AND s.is_confirmed=TRUE THEN 1 ELSE 0 END) AS cn,
 SUM(CASE WHEN t.resource='waf_service' AND s.period='year' AND s.is_confirmed=TRUE THEN 1 ELSE 0 END) AS cw,
 COUNT(*) AS tariff_count
FROM item_tariff_snapshots s JOIN tariffs t ON t.id=s.tariff_id GROUP BY s.item_id;
CREATE VIEW v_bi_item_cost_calculated AS
SELECT i.id AS item_id,r.id AS request_id,r.department_id,r.planning_year,r.status,r.source_type,
 i.category,i.name,i.review_state,r.budget_confirmed,r.period_months,
 CASE WHEN i.category='virtualization' AND t.tariff_count=3 THEN i.vcpu*t.tc+i.ram_gb*t.tr+i.hdd_gb*t.th END AS vm_month_exact,
 CASE WHEN i.category='virtualization' AND t.tariff_count=3 THEN ROUND(12*(i.vcpu*t.tc+i.ram_gb*t.tr+i.hdd_gb*t.th),2)
 WHEN i.category='neuro' AND t.tariff_count=1 THEN ROUND(i.qty*t.tn,2)
 WHEN i.category='waf' AND t.tariff_count=1 THEN ROUND(i.qty*t.tw,2)
 WHEN i.category IN ('equipment','software') THEN ROUND(i.qty*i.unit_price,2)
 WHEN i.category IN ('vipnet','llm') THEN i.item_cost END AS estimated_annual_cost,
 CASE WHEN i.category='virtualization' THEN COALESCE(t.tariff_count=3 AND t.cc=1 AND t.cr=1 AND t.ch=1,FALSE)
 WHEN i.category='neuro' THEN COALESCE(t.tariff_count=1 AND t.cn=1,FALSE)
 WHEN i.category='waf' THEN COALESCE(t.tariff_count=1 AND t.cw=1,FALSE) ELSE NULL END AS tariff_confirmed
FROM request_items i JOIN requests r ON r.id=i.request_id LEFT JOIN v_item_tariff_state t ON t.item_id=i.id;
CREATE VIEW v_bi_item_budget AS
SELECT c.*,ROUND(c.vm_month_exact,2) AS monthly_cost,
 ROUND(c.vm_month_exact*c.period_months,2) AS project_period_cost,
 CASE WHEN c.review_state='confirmed' AND (c.tariff_confirmed=TRUE OR c.category NOT IN ('virtualization','neuro','waf')) THEN c.estimated_annual_cost END AS confirmed_cost,
 CASE WHEN c.status IN ('S09','S10','S11','S12') THEN p.approved_cost END AS approved_cost,
 p.actual_cost,
 CASE WHEN c.estimated_annual_cost IS NULL THEN 'unknown'
 WHEN c.review_state<>'confirmed' OR c.tariff_confirmed=FALSE THEN 'review_required'
 ELSE 'confirmed' END AS cost_review_state
FROM v_bi_item_cost_calculated c LEFT JOIN v_bi_plan_fact p ON p.item_id=c.item_id;
CREATE VIEW v_bi_request_budget AS
SELECT r.id AS request_id,r.department_id,r.planning_year,r.status,r.source_type,r.budget_confirmed,
 COUNT(b.item_id) AS positions, SUM(b.estimated_annual_cost) AS known_estimated_cost,
 CASE WHEN COUNT(b.item_id)>0 AND COUNT(b.estimated_annual_cost)=COUNT(b.item_id) THEN SUM(b.estimated_annual_cost) END AS estimated_annual_cost,
 CASE WHEN COUNT(b.item_id)>0 AND COUNT(b.confirmed_cost)=COUNT(b.item_id) THEN SUM(b.confirmed_cost) END AS confirmed_cost,
 CASE WHEN COUNT(b.item_id)>0 AND COUNT(b.approved_cost)=COUNT(b.item_id) THEN SUM(b.approved_cost) END AS approved_cost,
 SUM(b.actual_cost) AS known_actual_cost,
 CASE WHEN COUNT(b.item_id)>0 AND COUNT(b.actual_cost)=COUNT(b.item_id) THEN SUM(b.actual_cost) END AS actual_cost,
 COUNT(b.item_id)-COUNT(b.estimated_annual_cost) AS missing_cost_positions,
 COUNT(b.item_id)-COUNT(b.confirmed_cost) AS unconfirmed_positions,
 CASE WHEN COUNT(b.item_id)>0 AND COUNT(b.confirmed_cost)=COUNT(b.item_id) AND r.budget_confirmed=TRUE THEN TRUE ELSE FALSE END AS budget_ready
FROM requests r LEFT JOIN v_bi_item_budget b ON b.request_id=r.id
GROUP BY r.id,r.department_id,r.planning_year,r.status,r.source_type,r.budget_confirmed;
DROP VIEW IF EXISTS v_bi_status_history;
CREATE VIEW v_bi_status_history AS
SELECT h.*,r.number,r.department_id,r.planning_year FROM request_history h JOIN requests r ON r.id=h.request_id;
CREATE INDEX ix_fifo ON requests(status,submitted_at,id);
