using Microsoft.Data.Sqlite;

record FixedBillInput(string Description, int DueDay = 10, string Category = "", int? PartyId = null, int? PlannedAccountId = null, int? PaymentMethodId = null, string CostCenter = "", string Notes = "");
record FixedBillBulkInput(string[] Descriptions, int DueDay = 10, string Category = "");
record FixedBillLaunchItem(int FixedBillId, long Amount, string Due);
record FixedBillLaunchInput(string Month, FixedBillLaunchItem[] Items);

// Contas fixas de valor variável: a lista é cadastrada uma vez e, a cada mês,
// o usuário informa apenas o valor de cada conta para gerar os lançamentos.
sealed partial class Ledger
{
    const string FixedBillsSql = """
        SELECT f.*,p.name AS partyName,a.name AS plannedAccountName,pm.name AS paymentMethodName,
        (SELECT t.amount FROM titles t WHERE t.fixedBillId=f.id AND t.deleted=0 AND t.cancelled=0 ORDER BY t.due DESC,t.id DESC LIMIT 1) AS lastAmount,
        (SELECT t.due FROM titles t WHERE t.fixedBillId=f.id AND t.deleted=0 AND t.cancelled=0 ORDER BY t.due DESC,t.id DESC LIMIT 1) AS lastDue
        FROM fixed_bills f LEFT JOIN parties p ON p.id=f.partyId LEFT JOIN accounts a ON a.id=f.plannedAccountId LEFT JOIN payment_methods pm ON pm.id=f.paymentMethodId
        WHERE f.companyId=@p0 AND f.active=1 ORDER BY f.sortOrder,f.id
        """;

    void EnsureFixedBillsSchema(SqliteConnection c)
    {
        if (Query(c, "SELECT name FROM sqlite_master WHERE type='table' AND name='fixed_bills'").Count > 0) return;
        if (Query(c, "SELECT id FROM titles LIMIT 1").Count > 0) Backup();
        using var migration = c.BeginTransaction();
        Run(c, """
            CREATE TABLE fixed_bills(
                id INTEGER PRIMARY KEY,companyId INTEGER NOT NULL REFERENCES companies(id),description TEXT NOT NULL,
                dueDay INTEGER NOT NULL DEFAULT 10 CHECK(dueDay BETWEEN 1 AND 31),category TEXT NOT NULL DEFAULT '',
                partyId INTEGER REFERENCES parties(id),plannedAccountId INTEGER REFERENCES accounts(id),
                paymentMethodId INTEGER REFERENCES payment_methods(id),costCenter TEXT NOT NULL DEFAULT '',notes TEXT NOT NULL DEFAULT '',
                sortOrder INTEGER NOT NULL DEFAULT 0,active INTEGER NOT NULL DEFAULT 1,created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP);
            CREATE INDEX ix_fixed_bills_company ON fixed_bills(companyId,active);
            ALTER TABLE titles ADD COLUMN fixedBillId INTEGER REFERENCES fixed_bills(id);
            CREATE INDEX ix_titles_fixed_bill ON titles(fixedBillId,due);
            """);
        migration.Commit();
    }

    static void ValidateFixedBill(SqliteConnection c, int company, FixedBillInput x)
    {
        if (x.DueDay < 1 || x.DueDay > 31) throw new ArgumentException("O dia de vencimento deve ficar entre 1 e 31.");
        if (x.PartyId.HasValue) Existing(c, "parties", x.PartyId.Value, company);
        if (x.PlannedAccountId.HasValue) Existing(c, "accounts", x.PlannedAccountId.Value, company);
        if (x.PaymentMethodId.HasValue) Existing(c, "payment_methods", x.PaymentMethodId.Value, company);
    }

    static string FixedBillCategory(string? category) => string.IsNullOrWhiteSpace(category) ? "CONTAS FIXAS" : category.Trim().ToUpperInvariant();

    public object FixedBill(int company, FixedBillInput x) => Write(c =>
    {
        Company(c, company); ValidateFixedBill(c, company, x); var description = Required(x.Description, "Descrição");
        if (Query(c, "SELECT id FROM fixed_bills WHERE companyId=@p0 AND active=1 AND description=@p1", company, description).Count > 0) throw new ArgumentException("Esta conta já está na lista de contas do mês.");
        var order = Number(Query(c, "SELECT COALESCE(MAX(sortOrder),0)+1 AS n FROM fixed_bills WHERE companyId=@p0", company)[0], "n");
        Run(c, "INSERT INTO fixed_bills(companyId,description,dueDay,category,partyId,plannedAccountId,paymentMethodId,costCenter,notes,sortOrder) VALUES(@p0,@p1,@p2,@p3,@p4,@p5,@p6,@p7,@p8,@p9)", company, description, x.DueDay, FixedBillCategory(x.Category), x.PartyId, x.PlannedAccountId, x.PaymentMethodId, RequiredOrEmpty(x.CostCenter), (x.Notes ?? "").Trim().ToUpperInvariant(), order);
        var id = Number(Query(c, "SELECT last_insert_rowid() AS id")[0], "id");
        Audit(c, company, "Cadastro de conta do mês", new { id, input = x }); return new { ok = true, id };
    });

    public object FixedBillsBulk(int company, FixedBillBulkInput x) => Write(c =>
    {
        Company(c, company); if (x.DueDay < 1 || x.DueDay > 31) throw new ArgumentException("O dia de vencimento deve ficar entre 1 e 31.");
        var names = (x.Descriptions ?? []).Select(n => (n ?? "").Trim().ToUpperInvariant()).Where(n => n.Length > 0).Distinct().ToList();
        if (names.Count == 0) throw new ArgumentException("Informe ao menos uma conta, uma por linha.");
        if (names.Count > 200 || names.Any(n => n.Length > 500)) throw new ArgumentException("Informe até 200 contas com até 500 caracteres cada.");
        var order = Number(Query(c, "SELECT COALESCE(MAX(sortOrder),0) AS n FROM fixed_bills WHERE companyId=@p0", company)[0], "n");
        var created = 0;
        foreach (var name in names)
        {
            if (Query(c, "SELECT id FROM fixed_bills WHERE companyId=@p0 AND active=1 AND description=@p1", company, name).Count > 0) continue;
            Run(c, "INSERT INTO fixed_bills(companyId,description,dueDay,category,sortOrder) VALUES(@p0,@p1,@p2,@p3,@p4)", company, name, x.DueDay, FixedBillCategory(x.Category), ++order); created++;
        }
        Audit(c, company, "Cadastro de contas do mês", new { created, x.DueDay }); return new { ok = true, created, skipped = names.Count - created };
    });

    public object EditFixedBill(int company, int id, FixedBillInput x) => Write(c =>
    {
        Existing(c, "fixed_bills", id, company); ValidateFixedBill(c, company, x); var description = Required(x.Description, "Descrição");
        if (Query(c, "SELECT id FROM fixed_bills WHERE companyId=@p0 AND active=1 AND description=@p1 AND id<>@p2", company, description, id).Count > 0) throw new ArgumentException("Já existe outra conta do mês com esta descrição.");
        Run(c, "UPDATE fixed_bills SET description=@p0,dueDay=@p1,category=@p2,partyId=@p3,plannedAccountId=@p4,paymentMethodId=@p5,costCenter=@p6,notes=@p7 WHERE id=@p8", description, x.DueDay, FixedBillCategory(x.Category), x.PartyId, x.PlannedAccountId, x.PaymentMethodId, RequiredOrEmpty(x.CostCenter), (x.Notes ?? "").Trim().ToUpperInvariant(), id);
        Audit(c, company, "Edição de conta do mês", new { id, input = x }); return new { ok = true };
    });

    // Removing keeps the lançamentos already created; it only stops offering the bill in the next months.
    public object DeleteFixedBill(int company, int id) => Write(c =>
    {
        Existing(c, "fixed_bills", id, company);
        Run(c, "UPDATE fixed_bills SET active=0 WHERE id=@p0", id);
        Audit(c, company, "Remoção de conta do mês", new { id }); return new { ok = true };
    });

    public object LaunchFixedBills(int company, FixedBillLaunchInput x, AuthIdentity? actor = null) => Write(c =>
    {
        Company(c, company);
        if (!DateOnly.TryParseExact((x.Month ?? "") + "-01", "yyyy-MM-dd", out var first)) throw new ArgumentException("Mês inválido.");
        var items = x.Items ?? [];
        if (items.Length == 0) throw new ArgumentException("Preencha o valor de ao menos uma conta.");
        if (items.Select(i => i.FixedBillId).Distinct().Count() != items.Length) throw new ArgumentException("Cada conta só pode ser lançada uma vez por mês.");
        var month = first.ToString("yyyy-MM"); var created = 0;
        foreach (var item in items)
        {
            Existing(c, "fixed_bills", item.FixedBillId, company); Money(item.Amount, true);
            var bill = Query(c, "SELECT * FROM fixed_bills WHERE id=@p0", item.FixedBillId)[0];
            if (Number(bill, "active") != 1) throw new ArgumentException($"A conta {bill["description"]} foi removida da lista.");
            var due = string.IsNullOrWhiteSpace(item.Due) ? first.AddDays(Math.Min(Convert.ToInt32(bill["dueDay"]), DateTime.DaysInMonth(first.Year, first.Month)) - 1) : Date(item.Due);
            if (due.ToString("yyyy-MM") != month) throw new ArgumentException($"O vencimento de {bill["description"]} precisa estar em {first:MM/yyyy}.");
            if (Query(c, "SELECT id FROM titles WHERE fixedBillId=@p0 AND deleted=0 AND cancelled=0 AND substr(due,1,7)=@p1", item.FixedBillId, month).Count > 0) throw new ArgumentException($"{bill["description"]} já foi lançada em {first:MM/yyyy}.");
            TitleCore(c, company, new TitleInput("payable", (string)bill["description"]!, item.Amount, due.ToString("yyyy-MM-dd"), bill["partyId"] is null ? null : Convert.ToInt32(bill["partyId"]), (string)bill["category"]!, (string)bill["notes"]!, CostCenter: (string)bill["costCenter"]!, PaymentMethodId: bill["paymentMethodId"] is null ? null : Convert.ToInt32(bill["paymentMethodId"]), PlannedAccountId: bill["plannedAccountId"] is null ? null : Convert.ToInt32(bill["plannedAccountId"])), actor);
            Run(c, "UPDATE titles SET fixedBillId=@p0 WHERE id=last_insert_rowid()", item.FixedBillId); created++;
        }
        Audit(c, company, "Lançamento das contas do mês", new { month, items }); return new { ok = true, created };
    });
}
