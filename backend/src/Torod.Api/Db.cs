using System.Data;
using System.Text.RegularExpressions;
using Dapper;
using MySqlConnector;

namespace Torod.Api;

/// <summary>One connection, inside a transaction when it came from <see cref="Db.Tx{T}"/>.</summary>
public sealed class Sql(MySqlConnection connection)
{
    public async Task<List<T>> All<T>(string sql, object? args = null) =>
        (await connection.QueryAsync<T>(sql, args)).AsList();

    /// <summary>Rows as they are, for lists that go straight to the reply.</summary>
    public async Task<List<Dictionary<string, object?>>> Rows(string sql, object? args = null) =>
        (await connection.QueryAsync(sql, args))
            .Select(r => new Dictionary<string, object?>((IDictionary<string, object?>)r)).ToList();

    public Task<T?> One<T>(string sql, object? args = null) => connection.QueryFirstOrDefaultAsync<T>(sql, args);

    public Task<T?> Value<T>(string sql, object? args = null) => connection.ExecuteScalarAsync<T>(sql, args);

    /// <summary>How many rows matched.</summary>
    public Task<int> Run(string sql, object? args = null) => connection.ExecuteAsync(sql, args);

    public Task<long> Insert(string sql, object? args = null) =>
        connection.ExecuteScalarAsync<long>(sql + "; SELECT LAST_INSERT_ID()", args);
}

public sealed partial class Db : IAsyncDisposable
{
    private readonly MySqlDataSource _source;

    private Db(MySqlDataSource source) => _source = source;

    public static async Task<Db> Open(string connectionString)
    {
        DefaultTypeMap.MatchNamesWithUnderscores = true;
        var settings = new MySqlConnectionStringBuilder(connectionString)
        {
            DateTimeKind = MySqlDateTimeKind.Utc,
            GuidFormat = MySqlGuidFormat.None,
            IgnoreCommandTransaction = true,
        };
        var name = settings.Database;
        if (!PlainName().IsMatch(name)) throw new InvalidOperationException("ConnectionStrings:Db needs a plain database name");

        var server = new MySqlConnectionStringBuilder(settings.ConnectionString) { Database = "", Pooling = false };
        await using (var first = new MySqlConnection(server.ConnectionString))
        {
            await first.ExecuteAsync($"CREATE DATABASE IF NOT EXISTS `{name}` CHARACTER SET utf8mb4");
        }

        var db = new Db(new MySqlDataSourceBuilder(settings.ConnectionString)
            .UseConnectionOpenedCallback(async (context, cancel) =>
            {
                await using var utc = new MySqlCommand("SET time_zone = '+00:00'", context.Connection);
                await utc.ExecuteNonQueryAsync(cancel);
            })
            .Build());
        await db.CreateTables();
        return db;
    }

    private async Task CreateTables()
    {
        using var file = new StreamReader(typeof(Db).Assembly.GetManifestResourceStream("schema.sql")!);
        var schema = await file.ReadToEndAsync();
        await Read(async sql =>
        {
            // Two servers starting together must not both change the tables.
            if (await sql.Value<int>("SELECT GET_LOCK(CONCAT(DATABASE(), '.tables'), 60)") != 1)
                throw new InvalidOperationException("another server is still changing the tables");
            try
            {
                await sql.Run(schema);
                await Migrations.Run(sql);
                var existing = (await sql.Rows("SHOW TRIGGERS")).Select(t => (string)t["Trigger"]!).ToHashSet();
                // The ledger only grows: the database itself refuses edits and deletes.
                foreach (var table in new[] { "ledger_txns", "ledger_entries" })
                foreach (var verb in new[] { "UPDATE", "DELETE" })
                {
                    var trigger = $"{table}_no_{verb.ToLowerInvariant()}";
                    if (existing.Contains(trigger)) continue;
                    await sql.Run($"""
                        CREATE TRIGGER {trigger} BEFORE {verb} ON {table}
                        FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ledger is append-only'
                        """);
                }
            }
            finally
            {
                await sql.Run("DO RELEASE_LOCK(CONCAT(DATABASE(), '.tables'))");
            }
            return true;
        });
    }

    /// <summary>For reads, and single statements that need no transaction.</summary>
    public async Task<T> Read<T>(Func<Sql, Task<T>> work)
    {
        await using var connection = await _source.OpenConnectionAsync();
        return await work(new Sql(connection));
    }

    /// <summary>Runs <paramref name="work"/> atomically, and again if MySQL picked it as a deadlock victim.</summary>
    public async Task<T> Tx<T>(Func<Sql, Task<T>> work)
    {
        for (var attempt = 1; ; attempt++)
        {
            await using var connection = await _source.OpenConnectionAsync();
            // Leaving this block without a commit rolls back.
            await using var transaction = await connection.BeginTransactionAsync(IsolationLevel.ReadCommitted);
            try
            {
                var result = await work(new Sql(connection));
                await transaction.CommitAsync();
                return result;
            }
            catch (MySqlException e) when (e.ErrorCode == MySqlErrorCode.LockDeadlock && attempt < 5)
            {
            }
        }
    }

    public Task Tx(Func<Sql, Task> work) => Tx(async sql =>
    {
        await work(sql);
        return true;
    });

    public ValueTask DisposeAsync() => _source.DisposeAsync();

    [GeneratedRegex(@"^\w+$")]
    private static partial Regex PlainName();
}
