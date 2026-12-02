-- БФТ: планирование потребности. Схема + тестовые данные для MySQL 8.0.16+ (MySQL Workbench)
-- Запуск: открыть файл в Workbench и нажать молнию (Execute).

-- Однократное развертывание в новой базе. Существующие базы не удаляются.
-- MySQL 8.0.16+. При повторном запуске используйте новую пустую схему.
CREATE DATABASE bft_nexora_v4 CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE bft_nexora_v4;

-- ---------- Справочники ----------
CREATE TABLE roles (
    code  VARCHAR(30)  PRIMARY KEY,
    title VARCHAR(100) NOT NULL
);

CREATE TABLE departments (
    id   INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(150) NOT NULL UNIQUE
);

CREATE TABLE users (
    id            INT AUTO_INCREMENT PRIMARY KEY,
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
    id         INT AUTO_INCREMENT PRIMARY KEY,
    resource   VARCHAR(20) NOT NULL,
    price      DECIMAL(14,4) NOT NULL,
    period     VARCHAR(10) NOT NULL,
    valid_from DATE NOT NULL,
    UNIQUE (resource, valid_from),
    CHECK (resource IN ('vcpu','ram_gb','hdd_gb','neuro_license','waf_service')),
    CHECK (price >= 0),
    CHECK (period IN ('month','year'))
);

CREATE TABLE resource_pools (
    id         INT AUTO_INCREMENT PRIMARY KEY,
    name       VARCHAR(100) NOT NULL UNIQUE,
    vcpu_total DECIMAL(22,10) NOT NULL,
    ram_total  DECIMAL(22,10) NOT NULL,
    hdd_total  DECIMAL(22,10) NOT NULL,
    vcpu_used  DECIMAL(22,10) NOT NULL DEFAULT 0,
    ram_used   DECIMAL(22,10) NOT NULL DEFAULT 0,
    hdd_used   DECIMAL(22,10) NOT NULL DEFAULT 0,
    CHECK (vcpu_total >= 0 AND ram_total >= 0 AND hdd_total >= 0),
    CHECK (vcpu_used  >= 0 AND ram_used  >= 0 AND hdd_used  >= 0),
    CHECK (vcpu_used <= vcpu_total AND ram_used <= ram_total AND hdd_used <= hdd_total)
);

-- Текущее потребление ВМ по подразделениям (лист «3.Текущие ресурсы ВМ ПЦ»)
CREATE TABLE department_resources (
    department_id INT PRIMARY KEY,
    vcpu          DECIMAL(22,10) NOT NULL,
    ram_gb        DECIMAL(22,10) NOT NULL,
    hdd_gb        DECIMAL(22,10) NOT NULL,
    cost_month    DECIMAL(20,8) NOT NULL,
    FOREIGN KEY (department_id) REFERENCES departments(id)
);

-- Текущие лицензии Нейрошлюза и WAF (листы 4 и 5)
CREATE TABLE department_services (
    department_id INT PRIMARY KEY,
    neuro_users   INT NOT NULL DEFAULT 0,
    waf_services  INT NOT NULL DEFAULT 0,
    FOREIGN KEY (department_id) REFERENCES departments(id)
);

-- ---------- Заявки ----------
CREATE TABLE requests (
    id            INT AUTO_INCREMENT PRIMARY KEY,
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
    updated_at    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    closed_at     DATETIME NULL,
    FOREIGN KEY (author_id)     REFERENCES users(id),
    FOREIGN KEY (department_id) REFERENCES departments(id),
    FOREIGN KEY (status)        REFERENCES request_statuses(code),
    FOREIGN KEY (current_step)  REFERENCES approval_route(step_order),
    FOREIGN KEY (executor_id)   REFERENCES users(id),
    CHECK (period_months BETWEEN 1 AND 12)
);
CREATE INDEX ix_requests_status ON requests(status);
CREATE INDEX ix_requests_dept   ON requests(department_id);

CREATE TABLE request_items (
    id          INT AUTO_INCREMENT PRIMARY KEY,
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
);

CREATE TABLE resource_reservations (
    id          INT AUTO_INCREMENT PRIMARY KEY,
    request_id  INT NOT NULL,
    pool_id     INT NOT NULL,
    vcpu        DECIMAL(22,10) NOT NULL DEFAULT 0,
    ram_gb      DECIMAL(22,10) NOT NULL DEFAULT 0,
    hdd_gb      DECIMAL(22,10) NOT NULL DEFAULT 0,
    released_at DATETIME NULL,
    FOREIGN KEY (request_id) REFERENCES requests(id),
    FOREIGN KEY (pool_id)    REFERENCES resource_pools(id),
    CHECK (vcpu >= 0 AND ram_gb >= 0 AND hdd_gb >= 0)
);

-- История: каждое действие по заявке (кто, что, когда, комментарий при возврате)
CREATE TABLE request_history (
    id          BIGINT AUTO_INCREMENT PRIMARY KEY,
    request_id  INT NOT NULL,
    actor_id    INT NULL,
    action      VARCHAR(30) NOT NULL,
    from_status VARCHAR(30) NULL,
    to_status   VARCHAR(30) NULL,
    step_order  INT NULL,
    comment     TEXT NULL,
    changes     JSON NULL,
    created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (request_id)  REFERENCES requests(id),
    FOREIGN KEY (actor_id)    REFERENCES users(id),
    FOREIGN KEY (from_status) REFERENCES request_statuses(code),
    FOREIGN KEY (to_status)   REFERENCES request_statuses(code)
);
CREATE INDEX ix_history_request ON request_history(request_id, created_at);

-- ---------- Тестовые данные ----------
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

-- Тарифы ВМ подтверждены ментором; WAF/Нейрошлюз — рабочие, не подтверждённые.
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
-- Ёмкость пула в опросном листе не указана (вопрос №4), значения total придуманы для демо.
-- used = сумма по листу 3.
INSERT INTO resource_pools(name,vcpu_total,ram_total,hdd_total,vcpu_used,ram_used,hdd_used)
SELECT 'Основной ПЦ',10000,26000,700000,SUM(vcpu),SUM(ram_gb),SUM(hdd_gb) FROM department_resources;

-- Пользователи локального демонстрационного стенда
-- Только локальная демонстрация. Пароль NexoraDemo2027!; заменить перед публикацией.
-- Проверка: PBKDF2-HMAC-SHA256, 600000 итераций, salt/digest hex. Backend должен реализовать проверку.
INSERT INTO users(login,password_hash,full_name,role_code,department_id,is_active) VALUES
('requester','pbkdf2_sha256$600000$0b556e651e64a3264ebef6263f272186$0b261ed9fcd10f683cc2a899d606a47de4322d9bbdb5ab03bf9cd1ddb88655bf','Демо: INI','INI',4,TRUE),
('head','pbkdf2_sha256$600000$766f5234080042d7b39a55df23cc48f1$ac4a8f9f177a69672210d3bc9c1dc345023d1f4edd2f9abca6f49ac211306a18','Демо: MGR','MGR',4,TRUE),
('owner','pbkdf2_sha256$600000$e723da24055210786d67b4bd9e237444$248c9e12fa1678a576cb0f93530ec6f4a36b156237a9ca260d5260475b85308d','Демо: OWN','OWN',5,TRUE),
('director','pbkdf2_sha256$600000$ca022a2eb2798729d6d03285edfe788f$e78db83f38a5d828a9949b03f19289de498478638e1a582f9a28c8c8279012fe','Демо: DIR','DIR',5,TRUE),
('approver','pbkdf2_sha256$600000$99633dcb6fd8df06f75d9dc045aef034$1a5776b33c8ed6f948d460833b20c92636d598222fdbcec0399e081d63e4b944','Демо: APR','APR',5,TRUE),
('executor','pbkdf2_sha256$600000$f323dabc0b37b2e7e13f91710e25dd04$8c7b6ce3c822ddaf1dc7cf30c06de5a1c7e8b72ce843e8c9863e0912cb6b69f7','Демо: EXE','EXE',5,TRUE),
('admin','pbkdf2_sha256$600000$0dd8a0a4f3523b52a3368f2184bdcd66$b8d01e695dd8ba4076602413b99957791884935f912c31e46da6da634bedd660','Демо: ADM','ADM',NULL,TRUE),
('bi','pbkdf2_sha256$600000$d5140867f8dea9e3f8a0dfe6af63f964$8d1984ef7e977e6c24a9f087efd57ebcc3ba1549a6772d9f760c4e7977225edd','Демо: BI','BI',NULL,TRUE);

-- Расширение: импорт не является поданной заявкой.
ALTER TABLE requests ADD COLUMN source_type ENUM('app','excel','demo') NOT NULL DEFAULT 'app', ADD COLUMN need_type ENUM('new','change','release') NULL;
ALTER TABLE request_items ADD COLUMN start_date DATE NULL, ADD COLUMN end_date DATE NULL, ADD COLUMN tokens_per_employee_day BIGINT NULL, ADD COLUMN expected_effect TEXT NULL, ADD COLUMN quantity_basis ENUM('additional','total','unknown') NOT NULL DEFAULT 'unknown', ADD COLUMN cost_month DECIMAL(16,2) NULL;
ALTER TABLE resource_pools ADD COLUMN is_demo BOOLEAN NOT NULL DEFAULT FALSE;
UPDATE resource_pools SET is_demo=TRUE WHERE name='Основной ПЦ';
CREATE TABLE import_batches (id BIGINT AUTO_INCREMENT PRIMARY KEY, file_name VARCHAR(255) NOT NULL, file_sha256 CHAR(64) NOT NULL UNIQUE, imported_at DATETIME DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE imported_needs (
 id BIGINT AUTO_INCREMENT PRIMARY KEY, batch_id BIGINT NOT NULL, department_id INT NOT NULL, planning_year INT NOT NULL,
 category VARCHAR(30) NOT NULL, name VARCHAR(200) NOT NULL, qty DECIMAL(22,10) NULL, vcpu DECIMAL(22,10) NULL, ram_gb DECIMAL(22,10) NULL, hdd_gb DECIMAL(22,10) NULL,
 employees TEXT NULL, quarter INT NULL, reason TEXT NULL, unit_price DECIMAL(16,4) NULL, reported_cost DECIMAL(16,2) NULL, tokens_per_employee_day BIGINT NULL, expected_effect TEXT NULL, budget_number VARCHAR(50) NULL,
 source_sheet VARCHAR(100) NOT NULL, source_cell VARCHAR(30) NOT NULL, UNIQUE(batch_id,source_sheet,source_cell),
 FOREIGN KEY(batch_id) REFERENCES import_batches(id), FOREIGN KEY(department_id) REFERENCES departments(id));
CREATE TABLE resource_snapshots (
 id BIGINT AUTO_INCREMENT PRIMARY KEY, department_id INT NOT NULL, observed_at DATETIME NULL, recorded_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP, batch_id BIGINT NULL,
 vcpu DECIMAL(22,10), ram_gb DECIMAL(22,10), hdd_gb DECIMAL(22,10), vm_cost_month DECIMAL(20,8), waf_services INT, waf_cost_year DECIMAL(16,2), neuro_users INT,
 source_type ENUM('excel','api','manual','demo') NOT NULL, FOREIGN KEY(department_id) REFERENCES departments(id), FOREIGN KEY(batch_id) REFERENCES import_batches(id), UNIQUE(batch_id,department_id));
CREATE TABLE item_tariff_snapshots (item_id INT NOT NULL, tariff_id INT NOT NULL, price DECIMAL(14,4) NOT NULL, period VARCHAR(10) NOT NULL, PRIMARY KEY(item_id,tariff_id), FOREIGN KEY(item_id) REFERENCES request_items(id), FOREIGN KEY(tariff_id) REFERENCES tariffs(id));
CREATE TABLE item_approvals (item_id INT PRIMARY KEY, approved_qty DECIMAL(22,10) NULL, approved_vcpu DECIMAL(22,10) NULL, approved_ram_gb DECIMAL(22,10) NULL, approved_hdd_gb DECIMAL(22,10) NULL, approved_cost DECIMAL(16,2) NULL, approved_at DATETIME NOT NULL, FOREIGN KEY(item_id) REFERENCES request_items(id));
CREATE TABLE fulfillment_events (id BIGINT AUTO_INCREMENT PRIMARY KEY, item_id INT NOT NULL, external_key VARCHAR(100) NOT NULL UNIQUE, event_type ENUM('allocate','release','cost') NOT NULL, occurred_at DATETIME NOT NULL, qty DECIMAL(22,10) NULL, vcpu DECIMAL(22,10) NULL, ram_gb DECIMAL(22,10) NULL, hdd_gb DECIMAL(22,10) NULL, actual_cost DECIMAL(16,2) NULL, source_type ENUM('manual','api','demo') NOT NULL, FOREIGN KEY(item_id) REFERENCES request_items(id));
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


-- ---------- Лимиты и фонд помощи (демонстрационные данные) ----------
-- Лимит включает выделенные ресурсы; фонд является частью общей ёмкости.
CREATE TABLE department_limits (
    pool_id INT NOT NULL,
    department_id INT NOT NULL,
    vcpu_limit DECIMAL(22,10) NOT NULL,
    ram_limit DECIMAL(22,10) NOT NULL,
    hdd_limit DECIMAL(22,10) NOT NULL,
    is_demo BOOLEAN NOT NULL DEFAULT FALSE,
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
-- По 20 vCPU, 80 ГБ RAM, 3000 ГБ HDD сверх текущего объёма каждому отделу.
INSERT INTO department_limits (pool_id,department_id,vcpu_limit,ram_limit,hdd_limit,is_demo)
SELECT p.id,d.department_id,d.vcpu+20,d.ram_gb+80,d.hdd_gb+3000,TRUE
FROM department_resources d CROSS JOIN resource_pools p WHERE p.name='Основной ПЦ';
INSERT INTO resource_help_fund (pool_id,vcpu_limit,ram_limit,hdd_limit,is_demo)
SELECT p.id,p.vcpu_total-SUM(l.vcpu_limit),p.ram_total-SUM(l.ram_limit),p.hdd_total-SUM(l.hdd_limit),TRUE
FROM resource_pools p JOIN department_limits l ON l.pool_id=p.id
GROUP BY p.id,p.vcpu_total,p.ram_total,p.hdd_total;
-- Для прототипа один пул; отдельные части резерва указываются отдельными строками.
ALTER TABLE resource_reservations ADD COLUMN funding_source ENUM('department','help_fund') NOT NULL DEFAULT 'department';
-- Уже выделенная из фонда часть входит в department_resources и в resource_pools.v*_used.
-- Отдельный учёт нужен, чтобы не вычитать её повторно из лимита отдела.
ALTER TABLE department_limits ADD COLUMN fund_vcpu_used DECIMAL(22,10) NOT NULL DEFAULT 0,
 ADD COLUMN fund_ram_used DECIMAL(22,10) NOT NULL DEFAULT 0,
 ADD COLUMN fund_hdd_used DECIMAL(22,10) NOT NULL DEFAULT 0;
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
-- ---------- Расчёты и аналитика ----------
-- Импорт 2027: тарифы на 1 января планового года, не текущие тарифы будущих лет.
CREATE VIEW v_import_tariffs AS
SELECT MAX(CASE WHEN resource='vcpu' THEN price END) AS tc,
 MAX(CASE WHEN resource='ram_gb' THEN price END) AS tr,
 MAX(CASE WHEN resource='hdd_gb' THEN price END) AS th,
 MAX(CASE WHEN resource='waf_service' THEN price END) AS tw,
 MAX(CASE WHEN resource='neuro_license' THEN price END) AS tn
FROM tariffs WHERE valid_from='2027-01-01';
CREATE OR REPLACE VIEW v_bi_imported_needs AS
SELECT n.*,d.name AS department_name,
 CASE WHEN n.category='virtualization' THEN ROUND(n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th,2) END AS calculated_month,
 CASE WHEN n.category='virtualization' THEN ROUND((n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th)*12,2)
 WHEN n.category='neuro' THEN n.qty*t.tn WHEN n.category='waf' THEN n.qty*t.tw END AS calculated_full_year,
 CASE WHEN n.category='llm' THEN n.qty*n.tokens_per_employee_day END AS tokens_day_total,
 CASE WHEN n.category='virtualization' THEN ROUND((n.vcpu*t.tc+n.ram_gb*t.tr+n.hdd_gb*t.th)*12,2) WHEN n.category='vipnet' THEN n.reported_cost WHEN n.category='neuro' THEN n.qty*t.tn WHEN n.category='waf' THEN n.qty*t.tw END AS known_budget_cost,
 CASE WHEN n.category IN ('neuro','waf') THEN 'total' WHEN n.category='virtualization' THEN 'additional' ELSE 'unknown' END AS quantity_basis
FROM imported_needs n JOIN departments d ON d.id=n.department_id CROSS JOIN v_import_tariffs t;
-- Годовая оценка ВМ за 12 месяцев согласно US-03; не является утверждённым бюджетом.
CREATE OR REPLACE VIEW v_bi_resource_snapshots AS
SELECT s.*,d.name AS department_name,
 s.vcpu*t.tc+s.ram_gb*t.tr+s.hdd_gb*t.th AS calculated_vm_month,
 (s.vcpu*t.tc+s.ram_gb*t.tr+s.hdd_gb*t.th)*12 AS calculated_vm_year,
 s.neuro_users*t.tn AS estimated_neuro_year
FROM resource_snapshots s JOIN departments d ON d.id=s.department_id CROSS JOIN v_import_tariffs t;
-- estimated_neuro_year: оценка при одной оплачиваемой лицензии на пользователя.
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
-- ВМ план/факт: фактические объёмы берутся из событий исполнения, не из qty.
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
-- Контракт Backend: в одной транзакции блокировать requests, resource_pools,
-- department_limits и resource_help_fund (SELECT ... FOR UPDATE), проверять все 3 остатка.
-- Фонд используется только после согласования. Резерв не должен превышать физический остаток.
-- При выделении увеличивать department_resources и resource_pools.used, уменьшать/закрывать резерв;
-- для фонда одновременно увеличивать fund_*_used отдела и *_used фонда. При высвобождении
-- возвращать ресурс в первоначальный источник; источник и объём записывать в историю.
-- Проверять права, переходы, обязательные поля, частичное утверждение и идемпотентность событий.
-- Для новых заявок выбирать тариф по плановому периоду и фиксировать в item_tariff_snapshots.
-- Годовой бюджет ВМ = сумма произведений объёмов на месячные тарифы * 12.
-- Срок проекта не уменьшает годовой бюджет. Неизвестный тариф блокирует утверждение.
-- WAF/Нейрошлюз: qty = общая потребность, quantity_basis='total'; текущие объёмы не прибавлять.
-- Для новых снимков источник manual/api, observed_at заполнить; суммы затрат и тарифы фиксировать.
-- Демо-аккаунты активны только для локального стенда; проверку хеша реализует Backend.

-- ---------- TO-BE v2: структура и контракт Backend ----------
ALTER TABLE requests ADD COLUMN contact VARCHAR(255) NULL,
 ADD COLUMN version_no INT NOT NULL DEFAULT 0,
 ADD COLUMN submitted_at DATETIME(6) NULL,
 ADD COLUMN budget_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
 ADD COLUMN approved_at DATETIME(6) NULL,
 ADD INDEX ix_fifo(status,submitted_at,id),
 ADD CHECK(version_no>=0);
ALTER TABLE request_history ADD COLUMN version_no INT NOT NULL DEFAULT 0,
 ADD COLUMN actor_kind ENUM('user','system') NOT NULL DEFAULT 'user',
 ADD COLUMN transition_code VARCHAR(4) NULL,
 ADD CHECK((actor_kind='system' AND actor_id IS NULL) OR (actor_kind='user' AND actor_id IS NOT NULL));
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
-- T20 допускает системный конфликт; actor_kind=system в журнале, проверка Backend.
ALTER TABLE request_history ADD FOREIGN KEY(transition_code) REFERENCES workflow_transitions(code);
CREATE TABLE request_versions (
 request_id INT NOT NULL, version_no INT NOT NULL, submitted_at DATETIME(6) NOT NULL,
 submitted_by INT NOT NULL, snapshot JSON NOT NULL, PRIMARY KEY(request_id,version_no),
 FOREIGN KEY(request_id) REFERENCES requests(id), FOREIGN KEY(submitted_by) REFERENCES users(id), CHECK(version_no>0));
CREATE TABLE request_assignments (
 request_id INT NOT NULL, version_no INT NOT NULL, role_code VARCHAR(30) NOT NULL, user_id INT NOT NULL,
 assigned_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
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
 decided_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
 PRIMARY KEY(request_id,version_no,pool_id), FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 FOREIGN KEY(pool_id) REFERENCES resource_help_fund(pool_id), FOREIGN KEY(director_id) REFERENCES users(id),
 CHECK(allowed_vcpu>=0 AND allowed_ram>=0 AND allowed_hdd>=0));
ALTER TABLE resource_reservations ADD COLUMN version_no INT NULL,
 ADD COLUMN item_id INT NULL, ADD FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 ADD FOREIGN KEY(item_id) REFERENCES request_items(id);
CREATE TABLE resource_allocations (
 id BIGINT AUTO_INCREMENT PRIMARY KEY, department_id INT NOT NULL, pool_id INT NOT NULL,
 item_id INT NULL, reservation_id INT NULL, funding_source ENUM('department','help_fund','unknown') NOT NULL,
 vcpu DECIMAL(22,10) NOT NULL, ram_gb DECIMAL(22,10) NOT NULL, hdd_gb DECIMAL(22,10) NOT NULL,
 released_vcpu DECIMAL(22,10) NOT NULL DEFAULT 0, released_ram DECIMAL(22,10) NOT NULL DEFAULT 0, released_hdd DECIMAL(22,10) NOT NULL DEFAULT 0,
 allocated_at DATETIME(6) NULL, source_type ENUM('excel','app','demo') NOT NULL,
 FOREIGN KEY(department_id) REFERENCES departments(id), FOREIGN KEY(pool_id) REFERENCES resource_pools(id),
 FOREIGN KEY(item_id) REFERENCES request_items(id), FOREIGN KEY(reservation_id) REFERENCES resource_reservations(id),
 CHECK(released_vcpu BETWEEN 0 AND vcpu AND released_ram BETWEEN 0 AND ram_gb AND released_hdd BETWEEN 0 AND hdd_gb));
-- Источник исторических ресурсов не подтверждён; автоматический возврат запрещён до уточнения.
INSERT INTO resource_allocations(department_id,pool_id,funding_source,vcpu,ram_gb,hdd_gb,source_type)
SELECT d.department_id,p.id,'unknown',d.vcpu,d.ram_gb,d.hdd_gb,'excel' FROM department_resources d CROSS JOIN resource_pools p;
ALTER TABLE request_items ADD COLUMN target_allocation_id BIGINT NULL,
 ADD FOREIGN KEY(target_allocation_id) REFERENCES resource_allocations(id),
 ADD COLUMN review_state ENUM('pending','confirmed','conflict') NOT NULL DEFAULT 'pending',
 ADD COLUMN budget_owner_department_id INT NULL, ADD FOREIGN KEY(budget_owner_department_id) REFERENCES departments(id);
ALTER TABLE fulfillment_events ADD COLUMN actor_id INT NULL, ADD FOREIGN KEY(actor_id) REFERENCES users(id),
 ADD COLUMN allocation_id BIGINT NULL, ADD FOREIGN KEY(allocation_id) REFERENCES resource_allocations(id);
CREATE TABLE data_quality_issues (
 id BIGINT AUTO_INCREMENT PRIMARY KEY, batch_id BIGINT NOT NULL, source_ref VARCHAR(150) NOT NULL,
 original_value VARCHAR(255) NULL, working_value VARCHAR(255) NULL, explanation TEXT NOT NULL,
 resolution ENUM('open','corrected','review_required') NOT NULL, FOREIGN KEY(batch_id) REFERENCES import_batches(id));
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
 (SELECT COUNT(*) FROM request_history h WHERE h.request_id=r.id AND h.to_status='S07' AND NOT(h.from_status <=> h.to_status)) AS returns_count,
 CASE WHEN r.closed_at IS NOT NULL AND r.submitted_at IS NOT NULL THEN TIMESTAMPDIFF(MINUTE,r.submitted_at,r.closed_at) END AS last_cycle_minutes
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
 GREATEST(0,i.vcpu-b.vcpu_free) AS vcpu_deficit,GREATEST(0,i.ram_gb-b.ram_free) AS ram_deficit,GREATEST(0,i.hdd_gb-b.hdd_free) AS hdd_deficit
FROM request_items i JOIN requests r ON r.id=i.request_id LEFT JOIN v_department_available b ON b.pool_id=i.pool_id AND b.department_id=r.department_id
WHERE i.category='virtualization' AND r.need_type='new' AND r.status IN ('S01','S02','S03','S04','S05','S06','S07');
-- Исходные оценки не равны подтверждённым суммам. Отдельно показывать статус проверки.
CREATE VIEW v_bi_import_budget AS
SELECT n.*,CASE WHEN category='virtualization' OR category IN ('neuro','waf','equipment','software','llm') THEN 'review_required' ELSE 'source_reported' END AS budget_review_state
FROM v_bi_imported_needs n;
-- Backend: все операции по заявке в одной транзакции; блокировать пул до изменения очереди/остатков,
-- заявки, лимиты и фонд в едином порядке. FIFO: сравнивать более ранние конкурирующие заявки
-- по submitted_at,id (включая S02/S03/S05); независимые пулы не блокируют друг друга.
-- При общей конкуренции за фонд/физический пул учитывать и другие ПЦ. При ожидании S04/S06 не менять.
-- T08: проверить версию, назначения, все этапы, подтверждение цены каждой позиции, FIFO,
-- физический остаток, остаток ПЦ и разрешение DIR именно этой версии. Закрепить только в T08.
-- Системный конфликт T20 -> S07 без списания; возврат/отказ снимает очередь.
-- T01/T12: snapshot JSON всех полей, позиций, тарифов; новый submitted_at и version_no.
-- T15: частичный отказ/аналог -> S07, не утверждать изменённую позицию без повторной подачи.
-- S09->S10->S11->S12: факт идемпотентен по external_key; проверять полное исполнение.
-- Для демо событий source_type=demo допустим только при requests.source_type=demo;
-- реальные отчёты исключают demo-заявки; демонстрационные отчёты фильтруют их отдельно.
-- Аудит неизменяем через API, SYS actor_id=NULL, доступ проверяется по роли, ПЦ, назначению, версии.
-- Для исходных ресурсов funding_source=unknown: не высвобождать до идентификации источника.
-- Для MVP одна инфраструктура; department_resources хранит агрегат ПЦ, не многопуловый баланс.
-- ---------- v3: единая логика стоимости (US-03) ----------
-- Совместимость: прежние имена таблиц и столбцов сохранены.
ALTER TABLE tariffs ADD COLUMN is_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
 ADD COLUMN confirmation_note VARCHAR(255) NULL;
UPDATE tariffs SET is_confirmed=TRUE, confirmation_note='Месячный тариф ВМ подтверждён ментором'
 WHERE resource IN ('vcpu','ram_gb','hdd_gb') AND valid_from='2027-01-01';
UPDATE tariffs SET confirmation_note='Рабочий тариф из инструкции; ментором не подтверждён'
 WHERE resource IN ('waf_service','neuro_license') AND valid_from='2027-01-01';
ALTER TABLE item_tariff_snapshots ADD COLUMN is_confirmed BOOLEAN NOT NULL DEFAULT FALSE;
-- Снимок хранит цену, период и признак подтверждения на момент расчёта.
-- Backend записывает их из выбранного тарифа; не обновляет задним числом.
-- item_cost = расчётная годовая стоимость позиции; review_state подтверждает позицию.
-- period_months = длительность проекта для аналитики, НЕ множитель годового бюджета.
-- Для VipNet item_cost = исходная сумма закупки; для LLM без тарифа NULL.
CREATE OR REPLACE VIEW v_import_tariffs AS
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
CREATE OR REPLACE VIEW v_bi_import_budget AS
SELECT n.*, CASE WHEN n.category='neuro' THEN 5 ELSE n.department_id END AS budget_owner_department_id, n.department_id AS consumer_department_id, n.known_budget_cost AS estimated_annual_cost,
 CAST(NULL AS DECIMAL(16,2)) AS project_period_cost,
 CAST(NULL AS DECIMAL(16,2)) AS confirmed_cost,
 CAST(NULL AS DECIMAL(16,2)) AS approved_cost,
 CAST(NULL AS DECIMAL(16,2)) AS actual_cost,
 CASE WHEN n.category='virtualization' THEN t.tc_confirmed AND t.tr_confirmed AND t.th_confirmed
 WHEN n.category='neuro' THEN t.tn_confirmed WHEN n.category='waf' THEN t.tw_confirmed ELSE NULL END AS tariff_confirmed,
 CASE WHEN n.known_budget_cost IS NULL THEN 'unknown'
 WHEN n.category='vipnet' THEN 'source_reported' ELSE 'review_required' END AS budget_review_state
FROM v_bi_imported_needs n CROSS JOIN v_import_tariffs t;
-- Импорт: срок проекта неизвестен; не подставлять 12 в стоимость за период.
-- Все импортированные суммы предварительные, даже если тариф ВМ подтверждён.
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
 i.budget_owner_department_id, COALESCE(i.budget_owner_department_id,CASE WHEN i.category='neuro' THEN 5 ELSE r.department_id END) AS effective_budget_owner_department_id, r.department_id AS consumer_department_id,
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
CREATE OR REPLACE VIEW v_bi_status_history AS
SELECT h.*,r.number,r.department_id,r.planning_year FROM request_history h JOIN requests r ON r.id=h.request_id;
-- Backend: T08 проверяет budget_ready, совпадение сохранённых item_cost/total_cost с годовым расчётом,
-- актуальную версию, назначения, FIFO и остатки в одной транзакции. VIEW не заменяет проверку прав.
-- При изменении позиции/тарифа сбросить подтверждение, пересчитать и сохранить новую версию при подаче.
-- Подтверждение рабочего тарифа выполняет уполномоченный пользователь с аудитом; старые снимки неизменны.
-- Для оборудования/ПО unit_price должен относиться к годовому бюджетному периоду.
-- Для LLM не вводить цену без подтверждённого источника; токены не являются денежной стоимостью.
-- Для BI фильтровать source_type и bi_department_scope на сервере; не смешивать импорт и заявки.
-- Не суммировать годовую стоимость с project_period_cost; NULL не заменять нулём.

-- ---------- v4: целостность и аналитика ----------
ALTER TABLE request_items ADD CHECK (start_date IS NULL OR end_date IS NULL OR end_date>=start_date),
 ADD CHECK (item_cost IS NULL OR item_cost>=0), ADD CHECK(cost_month IS NULL OR cost_month>=0),
 ADD CHECK(tokens_per_employee_day IS NULL OR tokens_per_employee_day>=0),
 ADD UNIQUE KEY uq_item_request_pool(id,request_id,pool_id);
ALTER TABLE requests ADD CHECK(total_cost IS NULL OR total_cost>=0);
ALTER TABLE item_approvals ADD CHECK(approved_cost IS NULL OR approved_cost>=0),
 ADD CHECK(approved_qty IS NULL OR approved_qty>=0), ADD CHECK(approved_vcpu IS NULL OR approved_vcpu>=0),
 ADD CHECK(approved_ram_gb IS NULL OR approved_ram_gb>=0), ADD CHECK(approved_hdd_gb IS NULL OR approved_hdd_gb>=0);
ALTER TABLE resource_reservations MODIFY version_no INT NOT NULL, MODIFY item_id INT NOT NULL,
 ADD FOREIGN KEY(item_id,request_id,pool_id) REFERENCES request_items(id,request_id,pool_id);
ALTER TABLE request_history ADD CHECK(to_status IS NULL OR to_status NOT IN ('S07','S08') OR (from_status <=> to_status) OR (comment IS NOT NULL AND CHAR_LENGTH(TRIM(comment))>0));
-- Новые позиции проверяются при подаче, а не при сохранении неполного черновика.
-- Исторические дробные vCPU в department_resources/imported_needs не изменяются.
CREATE TABLE version_tariff_snapshots (
 request_id INT NOT NULL, version_no INT NOT NULL, item_key INT NOT NULL,
 resource VARCHAR(20) NOT NULL, tariff_id INT NOT NULL, price DECIMAL(14,4) NOT NULL,
 period VARCHAR(10) NOT NULL, is_confirmed BOOLEAN NOT NULL,
 PRIMARY KEY(request_id,version_no,item_key,resource),
 FOREIGN KEY(request_id,version_no) REFERENCES request_versions(request_id,version_no),
 FOREIGN KEY(tariff_id) REFERENCES tariffs(id), CHECK(price>=0), CHECK(period IN ('month','year')));
-- Архив не ссылается на изменяемую позицию: item_key — ID внутри JSON версии.
-- Backend при успешной подаче сохраняет JSON и архив тарифов; текущие снимки используются
-- для текущего расчёта. При уточнении цены журналировать изменение; прежний архив не менять.
CREATE VIEW v_vm_request_demand AS
SELECT r.id AS request_id,r.version_no,r.department_id,r.status,r.source_type,i.pool_id,
 SUM(i.vcpu) AS requested_vcpu,SUM(i.ram_gb) AS requested_ram,SUM(i.hdd_gb) AS requested_hdd
FROM requests r JOIN request_items i ON i.request_id=r.id
WHERE i.category='virtualization' AND r.need_type='new'
GROUP BY r.id,r.version_no,r.department_id,r.status,r.source_type,i.pool_id;
CREATE VIEW v_vm_request_coverage AS
SELECT q.*, GREATEST(0,LEAST(q.requested_vcpu,b.vcpu_free,p.vcpu_free)) AS own_vcpu,
 GREATEST(0,LEAST(q.requested_ram,b.ram_free,p.ram_free)) AS own_ram,
 GREATEST(0,LEAST(q.requested_hdd,b.hdd_free,p.hdd_free)) AS own_hdd,
 GREATEST(0,q.requested_vcpu-GREATEST(0,b.vcpu_free)) AS vcpu_deficit,
 GREATEST(0,q.requested_ram-GREATEST(0,b.ram_free)) AS ram_deficit,
 GREATEST(0,q.requested_hdd-GREATEST(0,b.hdd_free)) AS hdd_deficit,
 p.vcpu_free AS physical_vcpu,p.ram_free AS physical_ram,p.hdd_free AS physical_hdd,
 f.vcpu_free AS fund_vcpu,f.ram_free AS fund_ram,f.hdd_free AS fund_hdd
FROM v_vm_request_demand q LEFT JOIN v_department_available b ON b.pool_id=q.pool_id AND b.department_id=q.department_id
LEFT JOIN v_pool_available p ON p.id=q.pool_id LEFT JOIN v_help_fund_available f ON f.pool_id=q.pool_id
WHERE q.status IN ('S01','S02','S03','S04','S05','S06','S07');
CREATE VIEW v_bi_vm_request_deficit AS
SELECT c.*, GREATEST(0,LEAST(c.requested_vcpu-c.own_vcpu,c.fund_vcpu,c.physical_vcpu-c.own_vcpu)) AS possible_fund_vcpu,
 GREATEST(0,LEAST(c.requested_ram-c.own_ram,c.fund_ram,c.physical_ram-c.own_ram)) AS possible_fund_ram,
 GREATEST(0,LEAST(c.requested_hdd-c.own_hdd,c.fund_hdd,c.physical_hdd-c.own_hdd)) AS possible_fund_hdd,
 GREATEST(0,c.requested_vcpu-c.own_vcpu-GREATEST(0,LEAST(c.fund_vcpu,c.physical_vcpu-c.own_vcpu))) AS unmet_vcpu,
 GREATEST(0,c.requested_ram-c.own_ram-GREATEST(0,LEAST(c.fund_ram,c.physical_ram-c.own_ram))) AS unmet_ram,
 GREATEST(0,c.requested_hdd-c.own_hdd-GREATEST(0,LEAST(c.fund_hdd,c.physical_hdd-c.own_hdd))) AS unmet_hdd
FROM v_vm_request_coverage c;
-- Использовать новый агрегат для решений; старый v_bi_vm_deficit только детализация.
CREATE VIEW v_bi_budget_by_owner AS
SELECT effective_budget_owner_department_id AS budget_owner_department_id,planning_year,source_type,category,status,
 COUNT(*) AS positions,SUM(estimated_annual_cost) AS known_estimated_cost,
 SUM(confirmed_cost) AS known_confirmed_cost,SUM(approved_cost) AS known_approved_cost,SUM(actual_cost) AS known_actual_cost,
 COUNT(*)-COUNT(estimated_annual_cost) AS missing_cost_positions,
 COUNT(*)-COUNT(confirmed_cost) AS unconfirmed_positions
FROM v_bi_item_budget GROUP BY effective_budget_owner_department_id,planning_year,source_type,category,status;
-- Для PnL группировать те же строки v_bi_item_budget по consumer_department_id.
-- Не складывать PnL и закупочный бюджет: это два разреза одних затрат.
-- Справочник FIFO — порядок кандидатов, не автоматический запрет между независимыми ПЦ.
-- Backend блокирует пул, заявку, лимиты и фонд в едином порядке; проверяет суммарный спрос,
-- конкуренцию по ПЦ/фонду/физической ёмкости, разрешение DIR и актуальную версию.
-- При подаче: контакт, даты, положительное количество для закупок, целые vCPU новых ВМ;
-- при повторной подаче: сбросить подтверждения и создать новый архив. Не удалять историю.
-- Не выдавать DB-учётные данные конечным пользователям; API проверяет роль, область и переход.
-- Демо и реальные заявки не смешивать на одном физическом стенде: демо меняет остатки.
-- Дополнительная защита БД. Backend по-прежнему проверяет полномочия и транзакционные правила.
DELIMITER $$
CREATE TRIGGER trg_requests_guard_update BEFORE UPDATE ON requests FOR EACH ROW
BEGIN
 IF OLD.status <> NEW.status THEN
  IF NOT EXISTS (SELECT 1 FROM workflow_transitions w WHERE w.from_status=OLD.status AND w.to_status=NEW.status) THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Forbidden status transition';
  END IF;
  IF NEW.status='S02' THEN
   IF NEW.contact IS NULL OR CHAR_LENGTH(TRIM(NEW.contact))=0 OR NEW.submitted_at IS NULL
      OR NEW.version_no<>OLD.version_no+1 OR (OLD.submitted_at IS NOT NULL AND NEW.submitted_at<=OLD.submitted_at) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Submission contact, version or timestamp invalid';
   END IF;
   IF NOT EXISTS (SELECT 1 FROM request_items i WHERE i.request_id=OLD.id) OR EXISTS (
    SELECT 1 FROM request_items i WHERE i.request_id=OLD.id AND (
     (NEW.need_type='new' AND i.category='virtualization' AND (i.vcpu<>FLOOR(i.vcpu) OR i.vcpu+i.ram_gb+i.hdd_gb<=0)) OR
     (NEW.need_type='new' AND i.category IN ('equipment','software','neuro','waf','llm') AND (i.qty IS NULL OR i.qty<=0))
    )) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid submitted quantities'; END IF;
  END IF;
 END IF;
END$$
CREATE TRIGGER trg_requests_guard_delete BEFORE DELETE ON requests FOR EACH ROW
BEGIN
 IF OLD.version_no>0 OR OLD.status<>'S01' THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Submitted request cannot be deleted'; END IF;
END$$
CREATE TRIGGER trg_history_guard_update BEFORE UPDATE ON request_history FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='History is append-only'; END$$
CREATE TRIGGER trg_history_guard_delete BEFORE DELETE ON request_history FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='History is append-only'; END$$
CREATE TRIGGER trg_versions_guard_update BEFORE UPDATE ON request_versions FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Version is immutable'; END$$
CREATE TRIGGER trg_versions_guard_delete BEFORE DELETE ON request_versions FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Version is immutable'; END$$
CREATE TRIGGER trg_version_tariff_guard_update BEFORE UPDATE ON version_tariff_snapshots FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Tariff archive is immutable'; END$$
CREATE TRIGGER trg_version_tariff_guard_delete BEFORE DELETE ON version_tariff_snapshots FOR EACH ROW
BEGIN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Tariff archive is immutable'; END$$
DELIMITER ;

-- ---------- Демо-набор v4 (самостоятельно смоделированные сценарии) ----------
-- Только изолированный стенд. Не импорт из 04_Демонстрационные_данные.xlsx.
START TRANSACTION;
INSERT INTO users(id,login,password_hash,full_name,role_code,department_id,is_active) VALUES (9,'requester_peer','pbkdf2_sha256$600000$62caa46f809886254ac857c5f25492a7$dbcef00ef5b414ae759233f12789f896bf29a10602e3c5b37663ebd73af71531','Демо: requester_peer','INI',4,TRUE);
INSERT INTO users(id,login,password_hash,full_name,role_code,department_id,is_active) VALUES (10,'requester_other','pbkdf2_sha256$600000$bdd0358dede62aaa76f818bfa822b328$847b5a3ee49fa973356aed43e4e1e528d708d340b56e5207110e8f1ed53fc3b0','Демо: requester_other','INI',6,TRUE);
INSERT INTO users(id,login,password_hash,full_name,role_code,department_id,is_active) VALUES (11,'head_other','pbkdf2_sha256$600000$be67cdf2074ee9e21bf333ab79815f2f$6d019221ce70c19b101283001b58be322f71e200c15e897f4cca160ec777a54e','Демо: head_other','MGR',6,TRUE);
INSERT INTO users(id,login,password_hash,full_name,role_code,department_id,is_active) VALUES (12,'owner_alt','pbkdf2_sha256$600000$358438932806cd4d86af8047a7eb35f4$7c621f226b31ead38f1bb4ca80ac085757b4fddd73a99e75429c56a406231b5d','Демо: owner_alt','OWN',5,TRUE);
INSERT INTO users(id,login,password_hash,full_name,role_code,department_id,is_active) VALUES (13,'executor_alt','pbkdf2_sha256$600000$ed592b5396bdc9c110aa51279666e5df$0dd505cc3b7259e87849930946c76c0cc7927a696e48788834de5793db5e7490','Демо: executor_alt','EXE',5,TRUE);
INSERT INTO user_roles SELECT id,role_code FROM users WHERE id BETWEEN 9 AND 13;
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (101,'DEMO-101',1,4,'S01',NULL,2027,'Демонстрационная потребность',6,NULL,NULL,'2026-11-30 11:00:00',NULL,0,0,NULL,NULL,'demo','new','demo@example.invalid','DEMO-B-101');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (101,101,'equipment','Демо оборудование',2,NULL,NULL,NULL,NULL,NULL,'Демонстрационный сценарий',NULL,NULL,'pending',4,'additional','2027-01-01','2027-06-30');
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (102,'DEMO-102',9,4,'S02',1,2027,'Демонстрационная потребность',6,20000,NULL,'2026-11-30 10:10:00','2026-11-30 10:10:00',1,0,NULL,NULL,'demo','new','demo@example.invalid','DEMO-B-102');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (102,102,'equipment','Демо оборудование',2,NULL,NULL,NULL,NULL,10000,'Демонстрационный сценарий',20000,NULL,'pending',4,'additional','2027-01-01','2027-06-30');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=102;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (102,1,'MGR',2,'2026-11-30 10:10:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (102,1,'OWN',3,'2026-11-30 10:10:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (102,1,'APR',5,'2026-11-30 10:10:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (102,9,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 10:10:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (103,'DEMO-103',1,4,'S05',3,2027,'Демонстрационная потребность',6,39390.67,NULL,'2026-11-30 10:20:00','2026-11-30 10:20:00',1,0,NULL,NULL,'demo','new','demo@example.invalid','DEMO-B-103');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (103,103,'virtualization','Демо ВМ',NULL,1,30,16,40,NULL,'Демонстрационный сценарий',39390.67,3282.56,'confirmed',4,'additional','2027-01-01','2027-06-30');
INSERT INTO item_tariff_snapshots(item_id,tariff_id,price,period,is_confirmed) SELECT 103,id,price,period,is_confirmed FROM tariffs WHERE resource IN ('vcpu','ram_gb','hdd_gb');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=103;
INSERT INTO version_tariff_snapshots SELECT 103,1,s.item_id,t.resource,s.tariff_id,s.price,s.period,s.is_confirmed FROM item_tariff_snapshots s JOIN tariffs t ON t.id=s.tariff_id WHERE s.item_id=103;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (103,1,'MGR',2,'2026-11-30 10:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (103,1,'OWN',3,'2026-11-30 10:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (103,1,'APR',5,'2026-11-30 10:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (103,1,'DIR',4,'2026-11-30 10:20:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (103,1,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 10:20:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (103,2,'user','transition','S02','S03',NULL,DATE_ADD('2026-11-30 10:20:00',INTERVAL 1 SECOND),1,'T02');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (103,3,'user','transition','S03','S04',NULL,DATE_ADD('2026-11-30 10:20:00',INTERVAL 2 SECOND),1,'T03');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (103,NULL,'system','transition','S04','S05',NULL,DATE_ADD('2026-11-30 10:20:00',INTERVAL 3 SECOND),1,'T05');
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (104,'DEMO-104',10,6,'S07',NULL,2027,'Демонстрационная потребность',6,NULL,NULL,'2026-11-30 10:30:00','2026-11-30 10:30:00',1,0,NULL,NULL,'demo','new','demo@example.invalid','DEMO-B-104');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (104,104,'equipment','Демо оборудование',1,NULL,NULL,NULL,NULL,NULL,'Демонстрационный сценарий',NULL,NULL,'pending',6,'additional','2027-01-01','2027-06-30');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=104;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (104,1,'MGR',11,'2026-11-30 10:30:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (104,1,'OWN',3,'2026-11-30 10:30:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (104,1,'APR',5,'2026-11-30 10:30:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (104,10,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 10:30:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (104,11,'user','transition','S02','S07','Уточнить обоснование',DATE_ADD('2026-11-30 10:30:00',INTERVAL 1 SECOND),1,'T13');
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (105,'DEMO-105',1,4,'S09',NULL,2027,'Демонстрационная потребность',6,18038.40,6,'2026-11-30 09:00:00','2026-11-30 09:00:00',1,1,'2026-11-30 09:00:00',NULL,'demo','new','demo@example.invalid','DEMO-B-105');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (105,105,'virtualization','Демо ВМ',NULL,1,6,8,20,NULL,'Демонстрационный сценарий',18038.40,1503.20,'confirmed',4,'additional','2027-01-01','2027-06-30');
INSERT INTO item_tariff_snapshots(item_id,tariff_id,price,period,is_confirmed) SELECT 105,id,price,period,is_confirmed FROM tariffs WHERE resource IN ('vcpu','ram_gb','hdd_gb');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=105;
INSERT INTO version_tariff_snapshots SELECT 105,1,s.item_id,t.resource,s.tariff_id,s.price,s.period,s.is_confirmed FROM item_tariff_snapshots s JOIN tariffs t ON t.id=s.tariff_id WHERE s.item_id=105;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (105,1,'MGR',2,'2026-11-30 09:00:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (105,1,'OWN',3,'2026-11-30 09:00:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (105,1,'APR',5,'2026-11-30 09:00:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (105,1,'EXE',6,'2026-11-30 09:00:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (105,1,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 09:00:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (105,2,'user','transition','S02','S03',NULL,DATE_ADD('2026-11-30 09:00:00',INTERVAL 1 SECOND),1,'T02');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (105,3,'user','transition','S03','S04',NULL,DATE_ADD('2026-11-30 09:00:00',INTERVAL 2 SECOND),1,'T03');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (105,NULL,'system','transition','S04','S06',NULL,DATE_ADD('2026-11-30 09:00:00',INTERVAL 3 SECOND),1,'T06');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (105,5,'user','transition','S06','S09',NULL,DATE_ADD('2026-11-30 09:00:00',INTERVAL 4 SECOND),1,'T08');
INSERT INTO item_approvals (item_id,approved_qty,approved_vcpu,approved_ram_gb,approved_hdd_gb,approved_cost,approved_at) VALUES (105,NULL,6,8,20,18038.40,'2026-11-30 09:00:00');
UPDATE requests SET approved_at=DATE_ADD('2026-11-30 09:00:00',INTERVAL 4 SECOND) WHERE id=105;
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (106,'DEMO-106',10,6,'S10',NULL,2027,'Демонстрационная потребность',6,30000,6,'2026-11-30 09:10:00','2026-11-30 09:10:00',1,1,'2026-11-30 09:10:00',NULL,'demo','new','demo@example.invalid','DEMO-B-106');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (106,106,'equipment','Демо оборудование',3,NULL,NULL,NULL,NULL,10000,'Демонстрационный сценарий',30000,NULL,'confirmed',6,'additional','2027-01-01','2027-06-30');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=106;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (106,1,'MGR',11,'2026-11-30 09:10:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (106,1,'OWN',3,'2026-11-30 09:10:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (106,1,'APR',5,'2026-11-30 09:10:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (106,1,'EXE',6,'2026-11-30 09:10:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (106,10,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 09:10:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (106,11,'user','transition','S02','S03',NULL,DATE_ADD('2026-11-30 09:10:00',INTERVAL 1 SECOND),1,'T02');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (106,3,'user','transition','S03','S06',NULL,DATE_ADD('2026-11-30 09:10:00',INTERVAL 2 SECOND),1,'T04');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (106,5,'user','transition','S06','S09',NULL,DATE_ADD('2026-11-30 09:10:00',INTERVAL 3 SECOND),1,'T08');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (106,6,'user','transition','S09','S10',NULL,DATE_ADD('2026-11-30 09:10:00',INTERVAL 4 SECOND),1,'T09');
INSERT INTO item_approvals (item_id,approved_qty,approved_vcpu,approved_ram_gb,approved_hdd_gb,approved_cost,approved_at) VALUES (106,3,NULL,NULL,NULL,30000,'2026-11-30 09:10:00');
UPDATE requests SET approved_at=DATE_ADD('2026-11-30 09:10:00',INTERVAL 3 SECOND) WHERE id=106;
INSERT INTO fulfillment_events (item_id,external_key,event_type,occurred_at,qty,actual_cost,source_type,actor_id) VALUES (106,'demo-106-1','allocate','2026-11-30 12:00:00',1,10000,'demo',6);
INSERT INTO requests (id,number,author_id,department_id,status,current_step,planning_year,justification,period_months,total_cost,executor_id,created_at,submitted_at,version_no,budget_confirmed,approved_at,closed_at,source_type,need_type,contact,budget_number) VALUES (107,'DEMO-107',9,4,'S12',NULL,2027,'Демонстрационная потребность',6,20000,6,'2026-11-30 09:20:00','2026-11-30 09:20:00',1,1,'2026-11-30 09:20:00','2026-11-30 09:20:00','demo','new','demo@example.invalid','DEMO-B-107');
INSERT INTO request_items (id,request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,unit_price,reason,item_cost,cost_month,review_state,budget_owner_department_id,quantity_basis,start_date,end_date) VALUES (107,107,'equipment','Демо оборудование',2,NULL,NULL,NULL,NULL,10000,'Демонстрационный сценарий',20000,NULL,'confirmed',4,'additional','2027-01-01','2027-06-30');
INSERT INTO request_versions(request_id,version_no,submitted_at,submitted_by,snapshot) SELECT r.id,1,r.submitted_at,r.author_id,JSON_OBJECT('number',r.number,'department_id',r.department_id,'contact',r.contact,'planning_year',r.planning_year,'budget_number',r.budget_number,'justification',r.justification,'period_months',r.period_months,'total_cost',r.total_cost,'need_type',r.need_type,'items',JSON_ARRAY(JSON_OBJECT('id',i.id,'category',i.category,'name',i.name,'qty',i.qty,'pool_id',i.pool_id,'vcpu',i.vcpu,'ram_gb',i.ram_gb,'hdd_gb',i.hdd_gb,'unit_price',i.unit_price,'item_cost',i.item_cost,'start_date',i.start_date,'end_date',i.end_date,'reason',i.reason,'budget_owner_department_id',i.budget_owner_department_id))) FROM requests r JOIN request_items i ON i.request_id=r.id WHERE r.id=107;
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (107,1,'MGR',2,'2026-11-30 09:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (107,1,'OWN',3,'2026-11-30 09:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (107,1,'APR',5,'2026-11-30 09:20:00');
INSERT INTO request_assignments (request_id,version_no,role_code,user_id,assigned_at) VALUES (107,1,'EXE',6,'2026-11-30 09:20:00');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,9,'user','transition','S01','S02',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 0 SECOND),1,'T01');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,2,'user','transition','S02','S03',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 1 SECOND),1,'T02');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,3,'user','transition','S03','S06',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 2 SECOND),1,'T04');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,5,'user','transition','S06','S09',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 3 SECOND),1,'T08');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,6,'user','transition','S09','S10',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 4 SECOND),1,'T09');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,6,'user','transition','S10','S11',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 5 SECOND),1,'T10');
INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,created_at,version_no,transition_code) VALUES (107,6,'user','transition','S11','S12',NULL,DATE_ADD('2026-11-30 09:20:00',INTERVAL 6 SECOND),1,'T11');
INSERT INTO item_approvals (item_id,approved_qty,approved_vcpu,approved_ram_gb,approved_hdd_gb,approved_cost,approved_at) VALUES (107,2,NULL,NULL,NULL,20000,'2026-11-30 09:20:00');
UPDATE requests SET closed_at=DATE_ADD('2026-11-30 09:20:00',INTERVAL 6 SECOND),approved_at=DATE_ADD('2026-11-30 09:20:00',INTERVAL 3 SECOND) WHERE id=107;
INSERT INTO fulfillment_events (item_id,external_key,event_type,occurred_at,qty,actual_cost,source_type,actor_id) VALUES (107,'demo-107-1','allocate','2026-11-30 09:20:05',2,20000,'demo',6);
INSERT INTO resource_reservations(request_id,pool_id,vcpu,ram_gb,hdd_gb,funding_source,version_no,item_id) VALUES (105,1,6,8,20,'department',1,105);
COMMIT;
-- Контроль расчёта на исходной потребности (ожидается 4299.02 / 51588.19 / 25794.10).
SELECT ROUND(150*15.342+16*119.131+4*22.905,2) AS monthly_cost,
 ROUND(12*(150*15.342+16*119.131+4*22.905),2) AS annual_cost,
 ROUND(6*(150*15.342+16*119.131+4*22.905),2) AS six_month_cost;
SELECT resource,price,period,is_confirmed FROM tariffs;
SELECT * FROM v_bi_import_budget;
SELECT * FROM v_bi_request_budget;

-- Контрольные запросы:
SELECT * FROM request_statuses ORDER BY code;
SELECT * FROM v_bi_snapshot_totals;
SELECT * FROM v_bi_import_totals;
SELECT * FROM v_bi_pool_balance;
SELECT * FROM v_bi_department_balance;
SELECT * FROM v_bi_fund_balance;
SELECT * FROM data_quality_issues;

SELECT * FROM v_bi_vm_request_deficit;
SELECT * FROM v_bi_budget_by_owner;
