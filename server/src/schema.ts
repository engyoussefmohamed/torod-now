/** Money columns are whole piastres. Times are UTC. */
export const schema: string[] = [
  `CREATE TABLE IF NOT EXISTS users (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    phone VARCHAR(20) NOT NULL UNIQUE,
    name VARCHAR(80) NOT NULL DEFAULT '',
    role ENUM('user','staff','admin') NOT NULL DEFAULT 'user',
    blocked BOOLEAN NOT NULL DEFAULT FALSE,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
  )`,
  `CREATE TABLE IF NOT EXISTS otps (
    phone VARCHAR(20) PRIMARY KEY,
    code_hash CHAR(64) NOT NULL,
    attempts INT NOT NULL DEFAULT 0,
    created_at DATETIME(3) NOT NULL,
    expires_at DATETIME(3) NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS sessions (
    token_hash CHAR(64) PRIMARY KEY,
    user_id BIGINT NOT NULL,
    expires_at DATETIME(3) NOT NULL,
    FOREIGN KEY (user_id) REFERENCES users(id)
  )`,
  `CREATE TABLE IF NOT EXISTS settings (
    name VARCHAR(60) PRIMARY KEY,
    value BIGINT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS files (
    id CHAR(36) PRIMARY KEY,
    owner_id BIGINT NOT NULL,
    mime VARCHAR(40) NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    FOREIGN KEY (owner_id) REFERENCES users(id)
  )`,
  `CREATE TABLE IF NOT EXISTS carrier_profiles (
    user_id BIGINT PRIMARY KEY,
    status ENUM('pending','approved','rejected','suspended') NOT NULL DEFAULT 'pending',
    id_front_file CHAR(36) NOT NULL,
    id_back_file CHAR(36) NOT NULL,
    selfie_file CHAR(36) NOT NULL,
    note VARCHAR(300) NULL,
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    FOREIGN KEY (user_id) REFERENCES users(id)
  )`,
  `CREATE TABLE IF NOT EXISTS vehicles (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    kind VARCHAR(20) NOT NULL,
    plate VARCHAR(30) NOT NULL,
    licence_file CHAR(36) NOT NULL,
    status ENUM('pending','approved','rejected') NOT NULL DEFAULT 'pending',
    KEY (user_id, kind, status),
    FOREIGN KEY (user_id) REFERENCES users(id)
  )`,
  `CREATE TABLE IF NOT EXISTS shipments (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    status VARCHAR(30) NOT NULL,
    creator_id BIGINT NOT NULL,
    counterparty_phone VARCHAR(20) NULL,
    buyer_id BIGINT NULL,
    seller_id BIGINT NULL,
    carrier_id BIGINT NULL,
    pickup POINT NOT NULL SRID 4326,
    pickup_address VARCHAR(300) NOT NULL,
    dropoff POINT NOT NULL SRID 4326,
    dropoff_address VARCHAR(300) NOT NULL,
    description VARCHAR(1000) NOT NULL,
    category VARCHAR(20) NOT NULL,
    weight_kg INT NOT NULL,
    vehicle_kind VARCHAR(20) NOT NULL,
    goods_price BIGINT NOT NULL,
    asked_fee BIGINT NOT NULL,
    fee_payer ENUM('buyer','seller','split') NOT NULL,
    offer_id BIGINT NULL,
    payment_id CHAR(36) NULL COMMENT 'the payment that is held',
    fee BIGINT NULL,
    buyer_total BIGINT NULL,
    commission BIGINT NULL,
    cancel_fee BIGINT NULL,
    pay_before DATETIME(3) NULL,
    deliver_before DATETIME(3) NULL,
    open_before DATETIME(3) NOT NULL,
    code_version INT NOT NULL DEFAULT 1,
    code_attempts INT NOT NULL DEFAULT 0,
    return_fault ENUM('buyer','seller') NULL,
    pickup_photo CHAR(36) NULL,
    carrier_lat DOUBLE NULL,
    carrier_lng DOUBLE NULL,
    carrier_seen_at DATETIME(3) NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    SPATIAL INDEX (pickup),
    KEY (status, pay_before), KEY (status, deliver_before), KEY (status, open_before),
    KEY (buyer_id), KEY (seller_id), KEY (carrier_id), KEY (counterparty_phone, status),
    FOREIGN KEY (creator_id) REFERENCES users(id),
    FOREIGN KEY (buyer_id) REFERENCES users(id),
    FOREIGN KEY (seller_id) REFERENCES users(id),
    FOREIGN KEY (carrier_id) REFERENCES users(id),
    CHECK (goods_price >= 0 AND asked_fee > 0)
  )`,
  `CREATE TABLE IF NOT EXISTS shipment_photos (
    shipment_id BIGINT NOT NULL,
    file_id CHAR(36) NOT NULL,
    PRIMARY KEY (shipment_id, file_id), KEY (file_id),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id),
    FOREIGN KEY (file_id) REFERENCES files(id)
  )`,
  `CREATE TABLE IF NOT EXISTS shipment_events (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    shipment_id BIGINT NOT NULL,
    from_status VARCHAR(30) NULL,
    to_status VARCHAR(30) NOT NULL,
    actor_id BIGINT NULL,
    note VARCHAR(500) NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id)
  )`,
  `CREATE TABLE IF NOT EXISTS offers (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    shipment_id BIGINT NOT NULL,
    carrier_id BIGINT NOT NULL,
    price BIGINT NOT NULL,
    eta_minutes INT NOT NULL,
    status ENUM('active','withdrawn','chosen') NOT NULL DEFAULT 'active',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY (shipment_id, carrier_id),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id),
    FOREIGN KEY (carrier_id) REFERENCES users(id),
    CHECK (price > 0)
  )`,
  `CREATE TABLE IF NOT EXISTS payments (
    id CHAR(36) PRIMARY KEY,
    shipment_id BIGINT NOT NULL,
    offer_id BIGINT NOT NULL,
    amount BIGINT NOT NULL,
    status ENUM('pending','failed','succeeded') NOT NULL DEFAULT 'pending',
    provider_ref VARCHAR(120) NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY (shipment_id, status),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id),
    CHECK (amount > 0)
  )`,
  // Money that must leave through the payment company. A worker sends each row once.
  `CREATE TABLE IF NOT EXISTS transfers (
    id CHAR(36) PRIMARY KEY,
    kind ENUM('refund','payout') NOT NULL,
    user_id BIGINT NULL,
    payment_id CHAR(36) NULL,
    destination VARCHAR(120) NULL,
    amount BIGINT NOT NULL,
    status ENUM('pending','processing','done','failed') NOT NULL DEFAULT 'pending',
    error VARCHAR(300) NULL,
    claimed_at DATETIME(3) NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY (status, claimed_at),
    FOREIGN KEY (user_id) REFERENCES users(id),
    FOREIGN KEY (payment_id) REFERENCES payments(id),
    CHECK (amount > 0)
  )`,
  `CREATE TABLE IF NOT EXISTS ledger_txns (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    ref VARCHAR(120) NOT NULL UNIQUE,
    shipment_id BIGINT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id)
  )`,
  `CREATE TABLE IF NOT EXISTS ledger_entries (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    txn_id BIGINT NOT NULL,
    account ENUM('provider','escrow','user','revenue') NOT NULL,
    owner_id BIGINT NULL COMMENT 'shipment for escrow, user for user',
    amount BIGINT NOT NULL COMMENT 'positive: we owe it or earned it',
    KEY (account, owner_id),
    FOREIGN KEY (txn_id) REFERENCES ledger_txns(id)
  )`,
  `CREATE TABLE IF NOT EXISTS disputes (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    shipment_id BIGINT NOT NULL,
    opened_by BIGINT NULL COMMENT 'null: opened by the system',
    reason VARCHAR(1000) NOT NULL,
    status ENUM('open','resolved') NOT NULL DEFAULT 'open',
    outcome VARCHAR(30) NULL,
    resolved_by BIGINT NULL,
    note VARCHAR(1000) NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY (status),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id)
  )`,
  `CREATE TABLE IF NOT EXISTS ratings (
    shipment_id BIGINT NOT NULL,
    from_id BIGINT NOT NULL,
    to_id BIGINT NOT NULL,
    stars TINYINT NOT NULL,
    comment VARCHAR(500) NULL,
    PRIMARY KEY (shipment_id, from_id, to_id), KEY (to_id),
    FOREIGN KEY (shipment_id) REFERENCES shipments(id),
    CHECK (stars BETWEEN 1 AND 5)
  )`,
  `CREATE TABLE IF NOT EXISTS notifications (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    shipment_id BIGINT NULL,
    text VARCHAR(300) NOT NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY (user_id, id),
    FOREIGN KEY (user_id) REFERENCES users(id)
  )`,
  `CREATE TABLE IF NOT EXISTS audit_log (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    actor_id BIGINT NOT NULL,
    action VARCHAR(60) NOT NULL,
    target VARCHAR(60) NOT NULL,
    detail JSON NULL,
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
  )`,
];

/** The ledger only grows: the database itself refuses edits and deletes. */
export const ledgerTriggers = ['ledger_txns', 'ledger_entries'].flatMap((table) =>
  ['UPDATE', 'DELETE'].map((verb) => ({
    name: `${table}_no_${verb.toLowerCase()}`,
    sql: `CREATE TRIGGER ${table}_no_${verb.toLowerCase()} BEFORE ${verb} ON ${table}
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ledger is append-only'`,
  })),
);
