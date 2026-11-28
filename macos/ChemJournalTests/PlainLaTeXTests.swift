import Testing
@testable import ChemJournal

@Suite("LaTeX als Klartext (Seitenleiste)")
struct PlainLaTeXTests {
    @Test("Typische Eingaben")
    func examples() {
        #expect(plainLaTeX("Testansatz mit $\\ce{Pd(PPh3)4}$ und $K_2CO_3$") == "Testansatz mit Pd(PPh₃)₄ und K₂CO₃")
        #expect(plainLaTeX("$R_f$ = 0.45") == "R_f = 0.45" || plainLaTeX("$R_f$ = 0.45") == "Rf = 0.45")
        #expect(plainLaTeX("$^1$H-NMR") == "¹H-NMR")
        #expect(plainLaTeX("Produkt $\\mathbf{3}$") == "Produkt 3")
        #expect(plainLaTeX("\\ce{C12H25Br}") == "C₁₂H₂₅Br")
        #expect(plainLaTeX("\\ce{SO4^2-}") == "SO₄²⁻")
        #expect(plainLaTeX("Ansatz EX-003 (Serie 24)") == "Ansatz EX-003 (Serie 24)")
        #expect(plainLaTeX("$\\alpha$-Methylstyrol") == "α-Methylstyrol")
    }
}
