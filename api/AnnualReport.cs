using System.Globalization;
using System.Text;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;

record AnnualMonth(int Month, long ReceivableScheduled, long PayableScheduled, long Received, long Paid)
{
    public long Result => Received - Paid;
}

record AnnualPlan(string Name, long[] Months)
{
    public long Total => Months.Sum();
}

record AnnualReportData(
    string Company,
    string Document,
    int Year,
    IReadOnlyList<AnnualMonth> Months,
    IReadOnlyList<AnnualPlan> ReceivablePlans,
    IReadOnlyList<AnnualPlan> PayablePlans);

sealed partial class Ledger
{
    AnnualReportData AnnualData(int company, int year)
    {
        if (year < 2000 || year > 2100) throw new ArgumentException("Ano inválido.");
        using var c = Open(); Company(c, company);
        var startText = $"{year:D4}-01-01"; var endText = $"{year + 1:D4}-01-01";
        var companyRow = Query(c, "SELECT name,cnpj FROM companies WHERE id=@p0", company)[0];
        var receivableScheduled = new long[12]; var payableScheduled = new long[12]; var received = new long[12]; var paid = new long[12];
        foreach (var row in Query(c, """
            SELECT kind,substr(due,6,2) AS month,SUM(amount) AS total FROM titles
            WHERE companyId=@p0 AND deleted=0 AND cancelled=0 AND due>=@p1 AND due<@p2
            GROUP BY kind,substr(due,6,2)
            """, company, startText, endText))
        {
            var month = int.Parse((string)row["month"]!, CultureInfo.InvariantCulture) - 1;
            if ((string)row["kind"]! == "payable") payableScheduled[month] += Number(row, "total"); else receivableScheduled[month] += Number(row, "total");
        }
        var receivablePlans = new Dictionary<string, long[]>(); var payablePlans = new Dictionary<string, long[]>();
        foreach (var row in Query(c, """
            SELECT t.kind,t.category,substr(s.date,6,2) AS month,
                   SUM(s.principal+s.interest+s.penalty+s.additional-s.discount) AS total
            FROM settlements s JOIN titles t ON t.id=s.titleId
            WHERE s.companyId=@p0 AND s.reversed=0 AND t.deleted=0 AND t.cancelled=0 AND s.date>=@p1 AND s.date<@p2
            GROUP BY t.kind,t.category,substr(s.date,6,2)
            """, company, startText, endText))
        {
            var month = int.Parse((string)row["month"]!, CultureInfo.InvariantCulture) - 1; var total = Number(row, "total");
            var plan = string.IsNullOrWhiteSpace(row["category"] as string) ? "SEM PLANO DE CONTAS" : ((string)row["category"]!).ToUpper(PtBr);
            var payable = (string)row["kind"]! == "payable";
            if (payable) paid[month] += total; else received[month] += total;
            var plans = payable ? payablePlans : receivablePlans;
            if (!plans.TryGetValue(plan, out var values)) plans[plan] = values = new long[12];
            values[month] += total;
        }
        static List<AnnualPlan> Plans(Dictionary<string, long[]> plans) => plans
            .Select(item => new AnnualPlan(item.Key, item.Value)).Where(plan => plan.Months.Any(value => value != 0))
            .OrderByDescending(plan => plan.Total).ThenBy(plan => plan.Name).ToList();
        return new AnnualReportData((string)companyRow["name"]!, (string)companyRow["cnpj"]!, year,
            Enumerable.Range(0, 12).Select(i => new AnnualMonth(i + 1, receivableScheduled[i], payableScheduled[i], received[i], paid[i])).ToList(),
            Plans(receivablePlans), Plans(payablePlans));
    }

    static readonly CultureInfo PtBr = CultureInfo.GetCultureInfo("pt-BR");

    public PdfReport AnnualReport(int company, int year)
    {
        lock (gate) return new PdfReport(AnnualReportPdf.Generate(AnnualData(company, year)), $"relatorio-anual-{year}.pdf");
    }

    public DownloadFile AnnualCsv(int company, int year)
    {
        lock (gate)
        {
            var data = AnnualData(company, year);
            static string E(string value) => "\"" + value.Replace("\"", "\"\"") + "\"";
            static string V(long cents) => (cents / 100m).ToString("0.00", PtBr);
            var lines = new List<string> { $"{E("RELATÓRIO ANUAL")};{E(data.Year.ToString(CultureInfo.InvariantCulture))};{E(data.Company)}", "" };
            lines.Add(string.Join(';', new[] { "MÊS", "A RECEBER PREVISTO", "A PAGAR PREVISTO", "RECEBIDO", "PAGO", "RESULTADO", "RESULTADO ACUMULADO" }.Select(E)));
            long accumulated = 0;
            foreach (var month in data.Months)
            {
                accumulated += month.Result;
                lines.Add(string.Join(';', new[] { E(AnnualReportPdf.MonthName(month.Month)), V(month.ReceivableScheduled), V(month.PayableScheduled), V(month.Received), V(month.Paid), V(month.Result), V(accumulated) }));
            }
            lines.Add(string.Join(';', new[] { E("TOTAL DO ANO"), V(data.Months.Sum(m => m.ReceivableScheduled)), V(data.Months.Sum(m => m.PayableScheduled)), V(data.Months.Sum(m => m.Received)), V(data.Months.Sum(m => m.Paid)), V(data.Months.Sum(m => m.Result)), V(accumulated) }));
            void PlanBlock(string title, IReadOnlyList<AnnualPlan> plans)
            {
                lines.Add(""); lines.Add(E(title));
                lines.Add(string.Join(';', new[] { "PLANO DE CONTAS" }.Concat(Enumerable.Range(1, 12).Select(AnnualReportPdf.MonthShort)).Append("TOTAL").Select(E)));
                foreach (var plan in plans) lines.Add(string.Join(';', new[] { E(plan.Name) }.Concat(plan.Months.Select(V)).Append(V(plan.Total))));
                lines.Add(string.Join(';', new[] { E("TOTAL") }.Concat(Enumerable.Range(0, 12).Select(i => V(plans.Sum(p => p.Months[i])))).Append(V(plans.Sum(p => p.Total)))));
            }
            PlanBlock("RECEITAS RECEBIDAS POR PLANO DE CONTAS", data.ReceivablePlans);
            PlanBlock("DESPESAS PAGAS POR PLANO DE CONTAS", data.PayablePlans);
            var content = Encoding.UTF8.GetPreamble().Concat(Encoding.UTF8.GetBytes(string.Join("\r\n", lines) + "\r\n")).ToArray();
            return new DownloadFile(content, $"relatorio-anual-{year}.csv");
        }
    }
}

static class AnnualReportPdf
{
    const string Teal = "#073F43";
    const string Orange = "#ED791B";
    const string Cream = "#F7F2EA";
    const string Muted = "#58706A";
    const string Red = "#B23A3A";
    static readonly CultureInfo PtBr = CultureInfo.GetCultureInfo("pt-BR");

    public static string MonthName(int month) => PtBr.DateTimeFormat.GetMonthName(month).ToUpper(PtBr);
    public static string MonthShort(int month) => PtBr.DateTimeFormat.GetAbbreviatedMonthName(month).TrimEnd('.').ToUpper(PtBr);

    public static byte[] Generate(AnnualReportData data)
    {
        QuestPDF.Settings.License = LicenseType.Community;
        return Document.Create(document => document.Page(page =>
        {
            page.Size(PageSizes.A4.Landscape());
            page.Margin(26);
            page.PageColor(Colors.White);
            page.DefaultTextStyle(style => style.FontSize(8).FontColor("#243532"));
            page.Header().Column(column =>
            {
                column.Item().Row(row =>
                {
                    row.RelativeItem().Column(left =>
                    {
                        left.Item().Text("monalisa").FontSize(24).ExtraBold().FontColor(Teal);
                        left.Item().Text("F I N A N C E I R O").FontSize(8).SemiBold().FontColor(Orange);
                    });
                    row.RelativeItem(2).AlignRight().Column(right =>
                    {
                        right.Item().AlignRight().Text("RELATÓRIO ANUAL").FontSize(14).Bold().FontColor(Teal);
                        right.Item().AlignRight().Text($"01/01/{data.Year} A 31/12/{data.Year}").FontSize(8).FontColor(Muted);
                    });
                });
                column.Item().PaddingTop(10).BorderTop(3).BorderColor(Orange).PaddingTop(7).Row(row =>
                {
                    row.RelativeItem().Text(data.Company).Bold().FontColor(Teal);
                    row.RelativeItem().AlignRight().Text(CompanyDocument(data.Document)).FontColor(Muted);
                });
            });
            page.Content().PaddingVertical(14).Column(column =>
            {
                column.Spacing(14);
                column.Item().Element(container => Summary(container, data));
                column.Item().Element(container => SectionTitle(container, "RESUMO MÊS A MÊS", "Previsto pelo vencimento dos lançamentos e realizado pelas baixas não estornadas"));
                column.Item().Element(container => MonthTable(container, data.Months));
                column.Item().EnsureSpace(110).Column(section =>
                {
                    section.Spacing(8);
                    section.Item().Element(container => SectionTitle(container, "RECEITAS RECEBIDAS POR PLANO DE CONTAS", "Valores recebidos em cada mês, com juros, multas e descontos"));
                    section.Item().Element(container => PlanTable(container, data.ReceivablePlans, Teal, "NENHUM RECEBIMENTO NESTE ANO."));
                });
                column.Item().EnsureSpace(110).Column(section =>
                {
                    section.Spacing(8);
                    section.Item().Element(container => SectionTitle(container, "DESPESAS PAGAS POR PLANO DE CONTAS", "Valores pagos em cada mês, com juros, multas e descontos"));
                    section.Item().Element(container => PlanTable(container, data.PayablePlans, Orange, "NENHUM PAGAMENTO NESTE ANO."));
                });
            });
            page.Footer().BorderTop(1).BorderColor("#D9E1DE").PaddingTop(7).Row(row =>
            {
                row.RelativeItem().Text($"EMITIDO EM {DateTime.Now:dd/MM/yyyy 'ÀS' HH:mm}").FontSize(7).FontColor(Muted);
                row.RelativeItem().AlignRight().Text(text =>
                {
                    text.DefaultTextStyle(style => style.FontSize(7).FontColor(Muted));
                    text.Span("PÁGINA "); text.CurrentPageNumber(); text.Span(" DE "); text.TotalPages();
                });
            });
        })).GeneratePdf();
    }

    static void Summary(IContainer container, AnnualReportData data)
    {
        var received = data.Months.Sum(m => m.Received); var paid = data.Months.Sum(m => m.Paid); var result = received - paid;
        container.Row(row =>
        {
            Card(row.RelativeItem(), "RECEBIDO NO ANO", received, Teal, $"PREVISTO: {Money(data.Months.Sum(m => m.ReceivableScheduled))}");
            row.ConstantItem(8);
            Card(row.RelativeItem(), "PAGO NO ANO", paid, Orange, $"PREVISTO: {Money(data.Months.Sum(m => m.PayableScheduled))}");
            row.ConstantItem(8);
            Card(row.RelativeItem(), "RESULTADO DO ANO", result, result < 0 ? Red : Teal, "RECEBIDO MENOS PAGO");
            row.ConstantItem(8);
            Card(row.RelativeItem(), "MÉDIA MENSAL", result / 12, result < 0 ? Red : Teal, "RESULTADO DIVIDIDO POR 12");
        });
    }

    static void Card(IContainer container, string label, long value, string color, string note) => container
        .Border(1).BorderColor("#DCE4E1").Background("#FBFCFB").Padding(10).Column(column =>
        {
            column.Item().Text(label).FontSize(7).SemiBold().FontColor(Muted);
            column.Item().PaddingTop(4).Text(Money(value)).FontSize(14).Bold().FontColor(color);
            column.Item().PaddingTop(3).Text(note).FontSize(6.8f).FontColor(Muted);
        });

    static void SectionTitle(IContainer container, string title, string subtitle) => container.Column(column =>
    {
        column.Item().Text(title).FontSize(10.5f).Bold().FontColor(Teal);
        column.Item().PaddingTop(2).Text(subtitle.ToUpper(PtBr)).FontSize(7).FontColor(Muted);
    });

    static void MonthTable(IContainer container, IReadOnlyList<AnnualMonth> months) => container.Table(table =>
    {
        table.ColumnsDefinition(columns => { columns.RelativeColumn(1.2f); for (var i = 0; i < 6; i++) columns.RelativeColumn(); });
        table.Header(header =>
        {
            Head(header, "MÊS"); Head(header, "A RECEBER PREVISTO", true); Head(header, "A PAGAR PREVISTO", true); Head(header, "RECEBIDO", true);
            Head(header, "PAGO", true); Head(header, "RESULTADO", true); Head(header, "RESULTADO ACUMULADO", true);
        });
        long accumulated = 0;
        foreach (var month in months)
        {
            accumulated += month.Result;
            Cell(table, MonthName(month.Month));
            Cell(table, Money(month.ReceivableScheduled), true);
            Cell(table, Money(month.PayableScheduled), true);
            Cell(table, Money(month.Received), true, Teal);
            Cell(table, Money(month.Paid), true, Orange);
            Cell(table, Money(month.Result), true, month.Result < 0 ? Red : null);
            Cell(table, Money(accumulated), true, accumulated < 0 ? Red : null);
        }
        var total = months.Sum(m => m.Result);
        Cell(table, "TOTAL DO ANO", bold: true);
        Cell(table, Money(months.Sum(m => m.ReceivableScheduled)), true, bold: true);
        Cell(table, Money(months.Sum(m => m.PayableScheduled)), true, bold: true);
        Cell(table, Money(months.Sum(m => m.Received)), true, Teal, true);
        Cell(table, Money(months.Sum(m => m.Paid)), true, Orange, true);
        Cell(table, Money(total), true, total < 0 ? Red : null, true);
        Cell(table, Money(accumulated), true, accumulated < 0 ? Red : null, true);
    });

    static void PlanTable(IContainer container, IReadOnlyList<AnnualPlan> plans, string color, string empty)
    {
        if (plans.Count == 0)
        {
            container.Background(Cream).Padding(12).AlignCenter().Text(empty).FontColor(Muted);
            return;
        }
        container.Table(table =>
        {
            table.ColumnsDefinition(columns => { columns.RelativeColumn(2.4f); for (var i = 0; i < 12; i++) columns.RelativeColumn(); columns.RelativeColumn(1.25f); });
            table.Header(header =>
            {
                Head(header, "PLANO DE CONTAS", small: true);
                for (var i = 1; i <= 12; i++) Head(header, MonthShort(i), true, true);
                Head(header, "TOTAL", true, true);
            });
            foreach (var plan in plans)
            {
                Cell(table, plan.Name, small: true);
                foreach (var value in plan.Months) Cell(table, Compact(value), true, small: true);
                Cell(table, Compact(plan.Total), true, color, true, true);
            }
            Cell(table, "TOTAL", bold: true, small: true);
            for (var i = 0; i < 12; i++) Cell(table, Compact(plans.Sum(p => p.Months[i])), true, bold: true, small: true);
            Cell(table, Compact(plans.Sum(p => p.Total)), true, color, true, true);
        });
    }

    static void Head(TableCellDescriptor header, string text, bool right = false, bool small = false)
    {
        var cell = header.Cell().Background(Teal).PaddingVertical(5).PaddingHorizontal(small ? 3 : 5);
        (right ? cell.AlignRight() : cell).Text(text).FontSize(small ? 6.3f : 6.8f).SemiBold().FontColor(Colors.White);
    }

    static void Cell(TableDescriptor table, string text, bool right = false, string? color = null, bool bold = false, bool small = false)
    {
        var cell = table.Cell().BorderBottom(0.6f).BorderColor("#E4E9E7").Background(bold ? Cream : Colors.White).PaddingVertical(5).PaddingHorizontal(small ? 3 : 5);
        var span = (right ? cell.AlignRight() : cell).Text(text).FontSize(small ? 6.3f : 7.2f).FontColor(color ?? "#243532");
        if (bold) span.SemiBold();
    }

    static string Money(long cents) => (cents / 100m).ToString("C", PtBr);
    static string Compact(long cents) => cents == 0 ? "-" : (cents / 100m).ToString("N2", PtBr);
    static string CompanyDocument(string value) => value.Length == 14
        ? $"{value[..2]}.{value[2..5]}.{value[5..8]}/{value[8..12]}-{value[12..]}"
        : value.Length == 11 ? $"{value[..3]}.{value[3..6]}.{value[6..9]}-{value[9..]}"
        : string.IsNullOrWhiteSpace(value) ? "SEM CNPJ INFORMADO" : value;
}
