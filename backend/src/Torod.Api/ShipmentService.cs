using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Torod.Api;

public sealed class ShipmentService(Db db, AppConfig config, ILogger<ShipmentService> log)
{
    private const int CodeTries = 5;

    // ---- shared steps ----

    /// <summary>Every change starts here: the row lock makes changes to one shipment happen one at a time.</summary>
    public async Task<Shipment> Lock(Sql sql, long id) =>
        await sql.One<Shipment>($"SELECT {Shipment.Columns} FROM shipments s WHERE s.id = @id FOR UPDATE", new { id })
        ?? throw new AppError("not_found");

    /// <summary>The only place a status changes. <paramref name="also"/> adds columns: "a = @a, b = @b".</summary>
    private static async Task Move(Sql sql, Shipment s, string to, long? actor, string? also = null, object? args = null, string? note = null)
    {
        if (!Status.CanMove(s.Status, to)) throw new AppError("wrong_status", new { status = s.Status });
        var values = new Dapper.DynamicParameters(args);
        values.AddDynamicParams(new { __to = to, __id = s.Id });
        await sql.Run($"UPDATE shipments SET status = @__to{(also is null ? "" : ", " + also)} WHERE id = @__id", values);
        await sql.Run(
            """
            INSERT INTO shipment_events (shipment_id, from_status, to_status, actor_id, note)
            VALUES (@Id, @from, @to, @actor, @note)
            """, new { s.Id, from = s.Status, to, actor, note });
        s.Status = to;
    }

    public static Task Tell(Sql sql, long? shipmentId, IEnumerable<long?> users, string text) => sql.Run(
        "INSERT INTO notifications (user_id, shipment_id, text) VALUES (@user, @shipmentId, @text)",
        users.Where(u => u is not null).Distinct().Select(user => new { user, shipmentId, text }));

    /// <summary>The ref is the same for every ending, so held money can only leave once.</summary>
    private static async Task Settle(Sql sql, Shipment s, Settlement how)
    {
        await Ledger.Write(sql, $"shipment:{s.Id}:settled", s.Id, how.Posts);
        if (how.Refund > 0) await Refund(sql, s.BuyerId, s.PaymentId!, how.Refund);
    }

    public static Task Refund(Sql sql, long? buyer, string paymentId, long amount) => sql.Run(
        """
        INSERT INTO transfers (id, kind, user_id, payment_id, amount)
        VALUES (@id, 'refund', @buyer, @paymentId, @amount)
        """, new { id = Guid.NewGuid().ToString(), buyer, paymentId, amount });

    private static AppError WrongStatus(Shipment s) => new("wrong_status", new { status = s.Status });

    // ---- codes ----

    private string CodeFor(Shipment s, string use)
    {
        var mac = HMACSHA256.HashData(Encoding.UTF8.GetBytes(config.Secret), Encoding.UTF8.GetBytes($"{use}:{s.Id}:{s.CodeVersion}"));
        return (BinaryPrimitives.ReadUInt32BigEndian(mac) % 1_000_000).ToString("D6");
    }

    private static (string Use, long? Holder)? CodeHolder(Shipment s) => s.Status switch
    {
        "heading_to_pickup" => ("pickup", s.SellerId),
        "in_transit" or "at_receiver" => ("delivery", s.BuyerId),
        "returning" => ("return", s.SellerId),
        _ => null,
    };

    /// <summary>The code this person should hold now. Never given to the carrier.</summary>
    public Task<object> MyCode(User me, long id, bool renew) => db.Tx<object>(async sql =>
    {
        var s = await Lock(sql, id);
        if (CodeHolder(s) is not { } now || now.Holder != me.Id) throw new AppError("not_found");
        if (renew)
        {
            s.CodeVersion++;
            await sql.Run("UPDATE shipments SET code_version = @CodeVersion, code_attempts = 0 WHERE id = @Id", s);
        }
        return new { use = now.Use, code = CodeFor(s, now.Use) };
    });

    /// <summary>Runs <paramref name="then"/> if the code is right. A wrong try is counted even though the step fails.</summary>
    private async Task<object> WithCode(User me, long id, string use, string from, string given, Func<Sql, Shipment, Task> then)
    {
        Check.Code(given);
        var failure = await db.Tx<string?>(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.CarrierId != me.Id) throw new AppError("not_found");
            if (s.Status != from) throw WrongStatus(s);
            if (s.CodeAttempts >= CodeTries) return "code_locked";
            if (!Auth.Same(given, CodeFor(s, use)))
            {
                await sql.Run("UPDATE shipments SET code_attempts = code_attempts + 1 WHERE id = @id", new { id });
                return "wrong_code";
            }
            await sql.Run("UPDATE shipments SET code_attempts = 0 WHERE id = @id", new { id });
            await then(sql, s);
            return null;
        });
        return failure is null ? await View(me, id) : throw new AppError(failure);
    }

    // ---- before the trip ----

    public async Task<object> Create(User me, NewShipment body)
    {
        var b = body.Checked();
        Check.That(b.OtherPhone != me.Phone, "otherPhone", "your own number");
        var id = await db.Tx(async sql =>
        {
            await Files.MustOwn(sql, me.Id, b.Photos);
            var settings = await Settings.Read(sql);
            var status = b.IsSale ? "awaiting_approval" : "open";
            var shipment = await sql.Insert(
                """
                INSERT INTO shipments (status, creator_id, counterparty_phone, buyer_id, seller_id, pickup, pickup_address,
                  dropoff, dropoff_address, description, category, weight_kg, vehicle_kind, goods_price, asked_fee, fee_payer, open_before)
                VALUES (@status, @me, @OtherPhone, @buyer, @seller, ST_SRID(POINT(@pLng, @pLat), 4326), @pAddress,
                  ST_SRID(POINT(@dLng, @dLat), 4326), @dAddress, @Description, @Category, @WeightKg, @VehicleKind,
                  @GoodsPrice, @AskedFee, @FeePayer, NOW(3) + INTERVAL @OpenHours HOUR)
                """, new
                {
                    status, me = me.Id, b.OtherPhone,
                    buyer = !b.IsSale || b.Role == "buyer" ? me.Id : (long?)null,
                    seller = !b.IsSale || b.Role == "seller" ? me.Id : (long?)null,
                    pLat = b.Pickup.Lat, pLng = b.Pickup.Lng, pAddress = b.Pickup.Address,
                    dLat = b.Dropoff.Lat, dLng = b.Dropoff.Lng, dAddress = b.Dropoff.Address,
                    b.Description, b.Category, b.WeightKg, b.VehicleKind, b.GoodsPrice, b.AskedFee, b.FeePayer, settings.OpenHours,
                });
            await sql.Run("INSERT INTO shipment_photos (shipment_id, file_id) VALUES (@shipment, @file)",
                b.Photos.Distinct().Select(f => new { shipment, file = f.ToString() }));
            await sql.Run("INSERT INTO shipment_events (shipment_id, to_status, actor_id) VALUES (@shipment, @status, @me)",
                new { shipment, status, me = me.Id });
            if (b.OtherPhone is not null)
            {
                var other = await sql.Value<long?>("SELECT id FROM users WHERE phone = @OtherPhone", new { b.OtherPhone });
                await Tell(sql, shipment, [other], "فيه شحنة مستنية موافقتك.");
            }
            return shipment;
        });
        return await View(me, id);
    }

    public async Task<object> Answer(User me, long id, bool accept)
    {
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.CounterpartyPhone != me.Phone) throw new AppError("not_found");
            if (s.Status != "awaiting_approval") throw WrongStatus(s);
            var side = s.BuyerId is null ? "buyer_id" : "seller_id";
            await Move(sql, s, accept ? "open" : "cancelled", me.Id, $"{side} = @me", new { me = me.Id });
            await Tell(sql, id, [s.CreatorId],
                accept ? "الطرف التاني وافق، وبنستقبل عروض دلوقتي." : "الطرف التاني رفض الشحنة.");
        });
        return await View(me, id);
    }

    public Task<object> Nearby(User me, double lat, double lng, double km)
    {
        Check.Point(lat, lng);
        Check.That(km is >= 1 and <= 500, "km", "1 to 500");
        return db.Read<object>(async sql =>
        {
            if (!await Carriers.CanCarry(sql, me.Id)) throw new AppError("not_carrier");
            // A box first so the spatial index can be used, then the true distance.
            var dLat = km / 110;
            var dLng = km / (110 * Math.Max(0.1, Math.Cos(lat * Math.PI / 180)));
            var rows = await sql.All<Shipment>(
                $"""
                SELECT {Shipment.Columns}, ST_Distance_Sphere(s.pickup, ST_SRID(POINT(@lng, @lat), 4326)) AS metres, o.price AS my_price
                FROM shipments s LEFT JOIN offers o ON o.shipment_id = s.id AND o.carrier_id = @me AND o.status = 'active'
                WHERE s.status = 'open' AND s.open_before > NOW(3)
                  AND MBRContains(ST_SRID(LINESTRING(POINT(@west, @south), POINT(@east, @north)), 4326), s.pickup)
                  AND s.buyer_id <> @me AND s.seller_id <> @me
                  AND s.vehicle_kind IN (SELECT kind FROM vehicles WHERE user_id = @me AND status = 'approved')
                HAVING metres <= @metres ORDER BY metres LIMIT 100
                """, new
                {
                    lat, lng, me = me.Id, metres = km * 1000,
                    west = Math.Max(-180, lng - dLng), south = Math.Max(-90, lat - dLat),
                    east = Math.Min(180, lng + dLng), north = Math.Min(90, lat + dLat),
                });
            return rows.Select(s => new Dictionary<string, object?>(s.Summary())
            {
                ["metres"] = (long)Math.Round(s.Metres!.Value), ["myPrice"] = s.MyPrice,
            });
        });
    }

    public Task Offer(User me, long id, long price, int etaMinutes)
    {
        Check.Amount(price, "price", 100);
        Check.That(etaMinutes is >= 1 and <= 20_160, "etaMinutes", "1 to 20160");
        return db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.Status != "open") throw WrongStatus(s);
            if (s.Has(me.Id)) throw new AppError("conflict_of_interest");
            if (!await Carriers.CanCarry(sql, me.Id, s.VehicleKind)) throw new AppError("not_carrier");
            if (Money.SellerShare(price, s.FeePayer) > s.GoodsPrice) throw new AppError("fee_over_goods");
            var settings = await Settings.Read(sql);
            var trips = await sql.Value<long>(
                "SELECT COUNT(*) FROM shipments WHERE carrier_id = @Id AND status = 'delivered'", new { me.Id });
            var cap = trips >= settings.TrustedAfterTrips ? settings.TrustedCarrierGoodsCap : settings.NewCarrierGoodsCap;
            if (s.GoodsPrice > cap) throw new AppError("over_cap", new { cap });
            await sql.Run(
                """
                INSERT INTO offers (shipment_id, carrier_id, price, eta_minutes) VALUES (@id, @me, @price, @etaMinutes) AS n
                ON DUPLICATE KEY UPDATE price = n.price, eta_minutes = n.eta_minutes, status = 'active'
                """, new { id, me = me.Id, price, etaMinutes });
            await Tell(sql, id, [s.Chooser], "وصلك عرض سعر جديد.");
        });
    }

    public Task WithdrawOffer(User me, long id) => db.Tx(async sql =>
    {
        await Lock(sql, id);
        var found = await sql.Run(
            "UPDATE offers SET status = 'withdrawn' WHERE shipment_id = @id AND carrier_id = @me AND status = 'active'",
            new { id, me = me.Id });
        if (found == 0) throw new AppError("offer_gone");
    });

    public Task<List<Dictionary<string, object?>>> Offers(User me, long id) => db.Read(async sql =>
    {
        var mine = await sql.Value<bool>(
            "SELECT EXISTS (SELECT 1 FROM shipments WHERE id = @id AND (buyer_id = @me OR seller_id = @me OR @staff))",
            new { id, me = me.Id, staff = me.IsStaff });
        if (!mine) throw new AppError("not_found");
        return await sql.Rows(
            """
            SELECT o.id, o.price, o.eta_minutes AS etaMinutes, o.status, u.id AS carrierId, u.name AS carrierName,
              (SELECT CAST(AVG(stars) AS DOUBLE) FROM ratings r WHERE r.to_id = u.id) AS rating,
              (SELECT COUNT(*) FROM shipments d WHERE d.carrier_id = u.id AND d.status = 'delivered') AS trips
            FROM offers o JOIN users u ON u.id = o.carrier_id
            WHERE o.shipment_id = @id AND o.status <> 'withdrawn' ORDER BY o.price, o.id
            """, new { id });
    });

    /// <summary>Whoever pays for the transport offers more, to interest carriers.</summary>
    public async Task<object> Raise(User me, long id, long askedFee)
    {
        Check.Amount(askedFee, "askedFee", 100);
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (!s.Has(me.Id)) throw new AppError("not_found");
            if (me.Id != s.Chooser) throw new AppError("forbidden");
            if (s.Status != "open") throw WrongStatus(s);
            // Not by pennies: every raise is told to the carriers.
            Check.That(askedFee >= s.AskedFee + 500, "askedFee", "at least 5 pounds more");
            if (Money.SellerShare(askedFee, s.FeePayer) > s.GoodsPrice) throw new AppError("fee_over_goods");
            await sql.Run("UPDATE shipments SET asked_fee = @askedFee WHERE id = @id", new { askedFee, id });
            var carriers = await sql.All<long>("SELECT carrier_id FROM offers WHERE shipment_id = @id AND status = 'active'", new { id });
            var pounds = (askedFee / 100m).ToString("#,0.##", System.Globalization.CultureInfo.InvariantCulture);
            await Tell(sql, id, carriers.Select(c => (long?)c), $"العميل رفع سعر النقل المقترح لـ {pounds} جنيه. تقدر تعدّل عرضك.");
        });
        return await View(me, id);
    }

    private sealed record OfferRow(long Id, long CarrierId, long Price);

    /// <summary>The price is what the chooser saw, so an offer raised a moment ago isn't accepted by mistake.</summary>
    public async Task<object> Choose(User me, long id, long offerId, long price)
    {
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (me.Id != s.BuyerId && me.Id != s.SellerId) throw new AppError("not_found");
            if (me.Id != s.Chooser) throw new AppError("forbidden");
            if (s.Status != "open") throw WrongStatus(s);
            var o = await sql.One<OfferRow>(
                """
                SELECT id, carrier_id, price FROM offers
                WHERE id = @offerId AND shipment_id = @id AND status = 'active' FOR UPDATE
                """, new { offerId, id });
            if (o is null || o.Price != price || !await Carriers.CanCarry(sql, o.CarrierId, s.VehicleKind))
                throw new AppError("offer_gone");
            var settings = await Settings.Read(sql);
            var t = Money.MakeTerms(s.GoodsPrice, o.Price, s.FeePayer, settings.CommissionBps, settings.CancelFeeBps);
            await sql.Run("UPDATE offers SET status = 'chosen' WHERE id = @Id", new { o.Id });
            await Move(sql, s, "awaiting_payment", me.Id,
                """
                offer_id = @offerId, carrier_id = @CarrierId, fee = @Fee, buyer_total = @BuyerTotal, commission = @Commission,
                cancel_fee = @CancelFee, service_fee = @serviceFee, pay_before = NOW(3) + INTERVAL @PayMinutes MINUTE
                """, new { offerId, o.CarrierId, t.Fee, t.BuyerTotal, t.Commission, t.CancelFee,
                    serviceFee = settings.ServiceFee(t.BuyerTotal), settings.PayMinutes });
            await Tell(sql, id, [s.BuyerId], "العرض اتحدد. ادفع عشان الناقل يتحرك.");
            await Tell(sql, id, [o.CarrierId], "عرضك اتقبل. استنى الدفع قبل ما تتحرك.");
        });
        return await View(me, id);
    }

    /// <summary>Called once the money is held, from the payment company or from the buyer's own balance.</summary>
    public async Task Funded(Sql sql, Shipment s, string paymentId, bool fromWallet)
    {
        var settings = await Settings.Read(sql);
        await Move(sql, s, "funded", s.BuyerId,
            """
            pay_before = NULL, payment_id = @paymentId, deliver_before = NOW(3) + INTERVAL @DeliveryHours HOUR,
            paid_from = @source, service_fee = @serviceFee,
            carrier_due_at = NOW(3) + INTERVAL (SELECT eta_minutes FROM offers WHERE id = offer_id) MINUTE
            """, new
            {
                paymentId, settings.DeliveryHours, source = fromWallet ? "wallet" : "card",
                serviceFee = fromWallet ? 0 : s.ServiceFee ?? 0,
            });
        await Tell(sql, s.Id, [s.CarrierId, s.SellerId], "الفلوس اتحجزت. الناقل يقدر يتحرك.");
    }

    // ---- the trip ----

    private async Task<object> CarrierStep(User me, long id, string to, string text)
    {
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.CarrierId != me.Id) throw new AppError("not_found");
            await Move(sql, s, to, me.Id);
            await Tell(sql, id, [s.BuyerId, s.SellerId], text);
        });
        return await View(me, id);
    }

    public Task<object> Head(User me, long id) => CarrierStep(me, id, "heading_to_pickup", "الناقل في الطريق للاستلام.");
    public Task<object> Arrive(User me, long id) => CarrierStep(me, id, "at_receiver", "الناقل وصل. عاين الشحنة قبل ما تدي الكود.");

    public Task<object> PickUp(User me, long id, string code, Guid photo) =>
        WithCode(me, id, "pickup", "heading_to_pickup", code, async (sql, s) =>
        {
            await Files.MustOwn(sql, me.Id, photo);
            await Move(sql, s, "in_transit", me.Id, "pickup_photo = @photo", new { photo = photo.ToString() });
            await Tell(sql, id, [s.BuyerId, s.SellerId], "الناقل استلم الشحنة وهي في الطريق.");
        });

    public Task<object> Deliver(User me, long id, string code) =>
        WithCode(me, id, "delivery", "at_receiver", code, (sql, s) => FinishDelivered(sql, s, me.Id));

    public Task<object> ConfirmReturn(User me, long id, string code) =>
        WithCode(me, id, "return", "returning", code, async (sql, s) =>
        {
            await Move(sql, s, "returned", me.Id);
            await Settle(sql, s, Money.Returned(s.Terms, s.Parties, s.ReturnFault == "buyer"));
            await Tell(sql, id, [s.BuyerId, s.SellerId], "البضاعة رجعت للبايع والحساب اتقفل.");
        });

    private static async Task FinishDelivered(Sql sql, Shipment s, long actor)
    {
        await Move(sql, s, "delivered", actor);
        await Settle(sql, s, Money.Delivered(s.Terms, s.Parties));
        await Tell(sql, s.Id, s.Everyone, "الشحنة اتسلمت والفلوس اتحولت.");
    }

    /// <summary>Where the carrier is, for everyone they are carrying for. Returns how many that is: at zero the app stops sharing.</summary>
    public async Task<int> Locate(User me, double lat, double lng)
    {
        Check.Point(lat, lng);
        return await db.Read(sql => sql.Run(
            """
            UPDATE shipments SET carrier_lat = @lat, carrier_lng = @lng, carrier_seen_at = NOW(3)
            WHERE carrier_id = @me AND status IN ('heading_to_pickup', 'in_transit', 'at_receiver', 'returning')
            """, new { lat, lng, me = me.Id }));
    }

    // ---- when it goes wrong ----

    /// <param name="seen">The status on the person's screen. What cancelling costs depends on it, so a change stops it.</param>
    public Task Cancel(User me, long id, string? seen) => db.Tx(async sql =>
    {
        var s = await Lock(sql, id);
        if (!s.Has(me.Id)) throw new AppError("not_found");
        if (seen is not null && seen != s.Status) throw WrongStatus(s);
        var late = s.CarrierIsLate;
        var from = s.Status;
        var byCarrier = me.Id == s.CarrierId;
        if (from == "awaiting_payment" && byCarrier)
        {
            // Nothing is paid yet, so the shipment goes back to taking offers.
            await Reopen(sql, s, me.Id, "withdrawn");
            return;
        }
        await Move(sql, s, "cancelled", me.Id);
        if (from == "funded" || (from == "heading_to_pickup" && byCarrier))
            await Settle(sql, s, Money.RefundedInFull(s.Terms, s.Parties, byBuyer: me.Id == s.BuyerId && !late));
        else if (from == "heading_to_pickup")
            await Settle(sql, s, Money.CancelledOnTheWay(s.Terms, s.Parties, byBuyer: me.Id == s.BuyerId));
        await Tell(sql, id, s.Everyone.Where(u => u != me.Id), "الشحنة اتلغت.");
    });

    private static async Task Reopen(Sql sql, Shipment s, long? actor, string offerStatus)
    {
        await sql.Run("UPDATE offers SET status = @offerStatus WHERE id = @OfferId", new { offerStatus, s.OfferId });
        await Move(sql, s, "open", actor,
            """
            offer_id = NULL, carrier_id = NULL, fee = NULL, buyer_total = NULL, commission = NULL, cancel_fee = NULL,
            service_fee = NULL,
            pay_before = NULL, open_before = GREATEST(open_before, NOW(3) + INTERVAL 1 HOUR)
            """);
        await Tell(sql, s.Id, s.Everyone, "الاختيار اتلغى والشحنة رجعت تستقبل عروض.");
    }

    /// <summary>The buyer inspects and says no. Sound goods go back; anything else waits for staff.</summary>
    public async Task<object> Refuse(User me, long id, bool goodsAreFine, string reason, Guid[] photos)
    {
        var why = Check.Text(reason, "reason", 3, 1000);
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.BuyerId != me.Id) throw new AppError("not_found");
            if (s.Status != "at_receiver") throw WrongStatus(s);
            if (goodsAreFine) await StartReturn(sql, s, me.Id, "buyer", why);
            else await OpenDispute(sql, s, me.Id, why, photos);
        });
        return await View(me, id);
    }

    private static async Task StartReturn(Sql sql, Shipment s, long actor, string fault, string note)
    {
        var settings = await Settings.Read(sql);
        await Move(sql, s, "returning", actor,
            "return_fault = @fault, code_attempts = 0, deliver_before = NOW(3) + INTERVAL @DeliveryHours HOUR",
            new { fault, settings.DeliveryHours }, note.Length > 500 ? note[..500] : note);
        await Tell(sql, s.Id, s.Everyone, "البضاعة راجعة للبايع.");
    }

    private static async Task OpenDispute(Sql sql, Shipment s, long? by, string reason, params Guid[] photos)
    {
        Check.That(photos.Length <= 5, "photos", "up to 5");
        if (photos.Length > 0) await Files.MustOwn(sql, by!.Value, photos);
        await Move(sql, s, "disputed", by);
        var dispute = await sql.Insert("INSERT INTO disputes (shipment_id, opened_by, reason) VALUES (@Id, @by, @reason)", new { s.Id, by, reason });
        await sql.Run("INSERT INTO dispute_photos (dispute_id, file_id) VALUES (@dispute, @file)",
            photos.Distinct().Select(f => new { dispute, file = f.ToString() }));
        await Tell(sql, s.Id, s.Everyone, "فيه بلاغ على الشحنة. الفلوس محجوزة لحد ما نراجعه.");
    }

    public async Task<object> Dispute(User me, long id, string reason, Guid[] photos)
    {
        var why = Check.Text(reason, "reason", 3, 1000);
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (!s.Has(me.Id)) throw new AppError("not_found");
            await OpenDispute(sql, s, me.Id, why, photos);
        });
        return await View(me, id);
    }

    public async Task<object> Resolve(User staff, long id, string outcome, string note)
    {
        Check.OneOf(outcome, "outcome", "deliver", "return_buyer_fault", "return_seller_fault", "refund");
        var why = Check.Text(note, "note", 3, 1000);
        await db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (s.Has(staff.Id)) throw new AppError("conflict_of_interest");
            if (s.Status != "disputed") throw WrongStatus(s);
            switch (outcome)
            {
                case "deliver":
                    await FinishDelivered(sql, s, staff.Id);
                    break;
                case "refund":
                    await Move(sql, s, "resolved", staff.Id);
                    await Settle(sql, s, Money.RefundedInFull(s.Terms, s.Parties));
                    await Tell(sql, id, s.Everyone, "البلاغ اتقفل والمبلغ راجع للمشتري.");
                    break;
                default:
                    await StartReturn(sql, s, staff.Id, outcome == "return_buyer_fault" ? "buyer" : "seller", why);
                    break;
            }
            await sql.Run(
                """
                UPDATE disputes SET status = 'resolved', outcome = @outcome, resolved_by = @staff, note = @why
                WHERE shipment_id = @id AND status = 'open'
                """, new { outcome, staff = staff.Id, why, id });
            await Audit(sql, staff, "dispute.resolve", $"shipment:{id}", new { outcome, note = why });
        });
        return await View(staff, id);
    }

    public Task Rate(User me, long id, long to, int stars, string? comment)
    {
        Check.That(stars is >= 1 and <= 5, "stars", "1 to 5");
        var text = comment is null ? null : Check.Text(comment, "comment", 0, 500);
        return db.Tx(async sql =>
        {
            var s = await Lock(sql, id);
            if (!s.Has(me.Id)) throw new AppError("not_found");
            if (s.Status is not ("delivered" or "returned")) throw WrongStatus(s);
            Check.That(to != me.Id && s.Has(to), "to", "someone else on this shipment");
            await sql.Run(
                """
                INSERT INTO ratings (shipment_id, from_id, to_id, stars, comment) VALUES (@id, @me, @to, @stars, @text) AS n
                ON DUPLICATE KEY UPDATE stars = n.stars, comment = n.comment
                """, new { id, me = me.Id, to, stars, text });
        });
    }

    /// <summary>Acts on deadlines that passed. Safe to run often, and from more than one server.</summary>
    public async Task Sweep()
    {
        var due = await db.Read(sql => sql.All<long>(
            """
            SELECT id FROM shipments WHERE status = 'awaiting_payment' AND pay_before < NOW(3)
            UNION ALL SELECT id FROM shipments WHERE status IN ('awaiting_approval', 'open') AND open_before < NOW(3)
            UNION ALL SELECT id FROM shipments WHERE status IN @OnTheJob AND deliver_before < NOW(3)
            """, new { Status.OnTheJob }));
        foreach (var id in due)
        {
            try
            {
                await db.Tx(sql => SweepOne(sql, id));
            }
            catch (Exception e)
            {
                // One shipment that fails must not hold up the others.
                log.LogError(e, "sweep of shipment {Id}", id);
            }
        }
    }

    private sealed class Late
    {
        public bool? Pay { get; set; }
        public bool? Offers { get; set; }
        public bool? Delivery { get; set; }
    }

    private async Task SweepOne(Sql sql, long id)
    {
        var s = await Lock(sql, id);
        // Checked again under the lock: it may have moved on since the list was made.
        var late = (await sql.One<Late>(
            """
            SELECT pay_before < NOW(3) AS pay, open_before < NOW(3) AS offers, deliver_before < NOW(3) AS delivery
            FROM shipments WHERE id = @id
            """, new { id }))!;
        if (s.Status == "awaiting_payment" && late.Pay == true)
        {
            await Reopen(sql, s, null, "active");
        }
        else if (s.Status is "awaiting_approval" or "open" && late.Offers == true)
        {
            await Move(sql, s, "expired", null);
            await Tell(sql, id, [s.CreatorId], "الشحنة انتهت مدتها.");
        }
        else if (Status.OnTheJob.Contains(s.Status) && late.Delivery == true)
        {
            await OpenDispute(sql, s, null, "الميعاد عدى من غير تسليم.");
        }
    }

    // ---- reading ----

    public Task<object> List(User me) => db.Read<object>(async sql =>
    {
        var rows = await sql.All<Shipment>(
            $"""
            SELECT {Shipment.Columns} FROM shipments s WHERE s.buyer_id = @Id OR s.seller_id = @Id OR s.carrier_id = @Id
              OR (s.counterparty_phone = @Phone AND s.status = 'awaiting_approval') ORDER BY s.id DESC LIMIT 100
            """, new { me.Id, me.Phone });
        return rows.Select(s => new Dictionary<string, object?>(s.Summary()) { ["myRoles"] = s.RolesOf(me.Id) });
    });

    private sealed record Person(long Id, string Name, string Phone);

    public Task<object> View(User me, long id) => db.Read<object>(async sql =>
    {
        var s = await sql.One<Shipment>($"SELECT {Shipment.Columns} FROM shipments s WHERE s.id = @id", new { id })
            ?? throw new AppError("not_found");
        var view = s.Summary();
        view["photos"] = await sql.All<string>("SELECT file_id FROM shipment_photos WHERE shipment_id = @id", new { id });
        var roles = s.RolesOf(me.Id);
        view["myRoles"] = roles;
        var asked = s.Status == "awaiting_approval" && s.CounterpartyPhone == me.Phone;
        if (roles.Count == 0 && !asked && !me.IsStaff)
        {
            if (s.Status != "open" || !await Carriers.CanCarry(sql, me.Id)) throw new AppError("not_found");
            view["myPrice"] = await sql.Value<long?>(
                "SELECT price FROM offers WHERE shipment_id = @id AND carrier_id = @me AND status = 'active'", new { id, me = me.Id });
            return view;
        }

        var users = await sql.All<Person>("SELECT id, name, phone FROM users WHERE id IN @ids",
            new { ids = s.Everyone.Where(u => u is not null).ToArray() });
        // Phones are shared once the money is held, so nobody is called about a deal that isn't on.
        object? Party(long? userId) => users.FirstOrDefault(u => u.Id == userId) is { } u
            ? new { u.Id, u.Name, Phone = s.PaymentId is not null || u.Id == me.Id || me.IsStaff ? u.Phone : null }
            : null;

        view["needsMyApproval"] = asked;
        view["unreadMessages"] = roles.Count > 0 ? await Chat.Unread(sql, id, me.Id) : 0;
        view["chatOpen"] = roles.Count > 0 && Chat.Open(s.Status);
        view["ratedByMe"] = await sql.All<long>(
            "SELECT to_id FROM ratings WHERE shipment_id = @id AND from_id = @me", new { id, me = me.Id });
        view["buyer"] = Party(s.BuyerId);
        view["seller"] = Party(s.SellerId);
        view["carrier"] = Party(s.CarrierId);
        view["money"] = s.Fee is null ? null : new
        {
            fee = s.Fee, buyerTotal = s.BuyerTotal,
            sellerGets = s.GoodsPrice - s.Terms.SellerFee,
            carrierGets = s.Fee - s.Commission, commission = s.Commission, cancelFee = s.CancelFee,
            serviceFee = s.ServiceFee ?? 0, paidFrom = s.PaidFrom,
        };
        view["payBefore"] = s.PayBefore;
        view["deliverBefore"] = s.DeliverBefore;
        view["carrierDueAt"] = s.CarrierDueAt;
        view["carrierIsLate"] = s.CarrierIsLate;
        view["pickupPhoto"] = s.PickupPhoto;
        view["carrierAt"] = s.CarrierSeenAt is null ? null : new { lat = s.CarrierLat, lng = s.CarrierLng, at = s.CarrierSeenAt };
        var reports = await sql.Rows(
            "SELECT id, reason, opened_by AS openedBy, created_at AS at FROM disputes WHERE shipment_id = @id ORDER BY id", new { id });
        var evidence = await sql.All<(long Dispute, string File)>(
            "SELECT p.dispute_id, p.file_id FROM dispute_photos p JOIN disputes d ON d.id = p.dispute_id WHERE d.shipment_id = @id", new { id });
        foreach (var r in reports) r["photos"] = evidence.Where(e => e.Dispute == (long)r["id"]!).Select(e => e.File);
        view["reports"] = reports;
        view["events"] = await sql.Rows(
            """
            SELECT from_status AS `from`, to_status AS `to`, note, created_at AS at
            FROM shipment_events WHERE shipment_id = @id ORDER BY id
            """, new { id });
        return view;
    });

    public static Task Audit(Sql sql, User who, string action, string target, object detail) => sql.Run(
        "INSERT INTO audit_log (actor_id, action, target, detail) VALUES (@Id, @action, @target, @detail)",
        new { who.Id, action, target, detail = JsonSerializer.Serialize(detail, JsonSerializerOptions.Web) });
}
