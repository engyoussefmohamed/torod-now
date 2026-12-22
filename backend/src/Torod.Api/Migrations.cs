namespace Torod.Api;

public static class Migrations
{
    /// <summary>
    /// Changes made after schema.sql, in order. Never edit or reorder one that has run: add another.
    /// One statement each, because MySQL can't roll back half of a table change.
    /// </summary>
    public static readonly string[] All =
    [
        """
        ALTER TABLE payments
          ADD source ENUM('card','wallet') NOT NULL DEFAULT 'card',
          ADD order_ref VARCHAR(60) NULL COMMENT 'the payment company''s order',
          ADD url VARCHAR(1000) NULL,
          ADD checked_at DATETIME(3) NULL,
          ADD UNIQUE KEY (order_ref)
        """,
        """
        ALTER TABLE shipments
          ADD service_fee BIGINT NULL COMMENT 'on top of buyer_total',
          ADD paid_from ENUM('card','wallet') NULL
        """,
        """
        ALTER TABLE transfers
          ADD method VARCHAR(20) NULL,
          ADD holder VARCHAR(120) NULL,
          ADD bank VARCHAR(20) NULL,
          ADD tries INT NOT NULL DEFAULT 0
        """,
        """
        CREATE TABLE otp_sends (
          phone VARCHAR(20) NOT NULL,
          day DATE NOT NULL,
          sent INT NOT NULL,
          PRIMARY KEY (phone, day)
        )
        """,
        """
        CREATE TABLE daily_checks (
          day DATE PRIMARY KEY,
          checked INT NOT NULL,
          problems JSON NOT NULL,
          created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3)
        )
        """,
        """
        CREATE TABLE dispute_photos (
          dispute_id BIGINT NOT NULL,
          file_id CHAR(36) NOT NULL,
          PRIMARY KEY (dispute_id, file_id), KEY (file_id),
          FOREIGN KEY (dispute_id) REFERENCES disputes(id),
          FOREIGN KEY (file_id) REFERENCES files(id)
        )
        """,
        "ALTER TABLE users ADD notices_seen_id BIGINT NOT NULL DEFAULT 0",
        "ALTER TABLE shipments ADD KEY (pickup_photo)",
        """
        ALTER TABLE payments
          MODIFY shipment_id BIGINT NULL,
          MODIFY offer_id BIGINT NULL,
          ADD payer_id BIGINT NULL COMMENT 'set instead of the shipment when someone pays what they owe us',
          ADD FOREIGN KEY (payer_id) REFERENCES users(id)
        """,
        "ALTER TABLE shipments ADD carrier_due_at DATETIME(3) NULL COMMENT 'when the carrier promised to be at the pickup'",
        """
        CREATE TABLE messages (
          id BIGINT AUTO_INCREMENT PRIMARY KEY,
          shipment_id BIGINT NOT NULL,
          sender_id BIGINT NOT NULL,
          text VARCHAR(1000) NOT NULL,
          created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
          KEY (shipment_id, id), KEY (sender_id, created_at),
          FOREIGN KEY (shipment_id) REFERENCES shipments(id),
          FOREIGN KEY (sender_id) REFERENCES users(id)
        )
        """,
        """
        CREATE TABLE message_reads (
          shipment_id BIGINT NOT NULL,
          user_id BIGINT NOT NULL,
          last_id BIGINT NOT NULL,
          PRIMARY KEY (shipment_id, user_id),
          FOREIGN KEY (shipment_id) REFERENCES shipments(id),
          FOREIGN KEY (user_id) REFERENCES users(id)
        )
        """,
    ];

    public static async Task Run(Sql sql)
    {
        await sql.Run("CREATE TABLE IF NOT EXISTS migrations (id INT PRIMARY KEY, ran_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3))");
        var done = await sql.Value<int>("SELECT COUNT(*) FROM migrations");
        for (var i = done; i < All.Length; i++)
        {
            await sql.Run(All[i]);
            await sql.Run("INSERT INTO migrations (id) VALUES (@id)", new { id = i + 1 });
        }
    }
}
