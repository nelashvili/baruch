import Foundation
import Testing
@testable import BaruchNotes

/// Names in Hebrew and Latin letters. Both languages are asked: `SpeakerNamer.matches` is Blood's.
struct NameSoundsTests {
    /// One name on each line, in Hebrew and then as it is written in Latin letters.
    private static let names = """
        דנה Dana Danna Danah
        דינה Dina Deena Dinah
        נועה Noa Noah
        נועם Noam
        רפי Rafi Rafy Raffi
        עומרי Omri
        עמרי Omri
        עומר Omer
        איתי Itai Itay Ittai
        איתן Eitan Eytan Etan
        יעל Yael
        מיכל Michal Mikhal
        מיכאל Michael
        מאיה Maya Maia
        מיה Mia
        שירה Shira
        שירי Shiri
        שיר Shir
        רון Ron
        רונן Ronen
        רונית Ronit
        רן Ran
        דן Dan
        דניאל Daniel
        דניאלה Daniela Daniella
        טל Tal
        גל Gal
        גיל Gil
        חן Chen Hen
        חיים Haim Chaim Chayim
        חנה Hana Hanna Chana Hannah
        שי Shai Shay
        עדי Adi Edi
        עידו Ido
        אורי Uri Ori
        אורלי Orly Orli
        אור Or
        ליאור Lior
        לירון Liron
        ליאת Liat
        לאה Lea Leah
        אלון Alon
        אילן Ilan
        אילנה Ilana
        אייל Eyal Ayal
        אסף Asaf Assaf
        אבי Avi
        אביב Aviv
        אביגיל Avigail Abigail
        אברהם Avraham Abraham
        יוסי Yossi Yosi
        יוסף Yosef Yossef Joseph Josef
        יונתן Yonatan Jonathan
        יובל Yuval
        יואב Yoav
        יואל Yoel Joel
        יאיר Yair
        יהודה Yehuda
        יעקב Yaakov Jacob
        יצחק Yitzhak Itzhak Yitzchak Isaac
        כהן Cohen Kohen
        לוי Levi Levy
        משה Moshe
        שלמה Shlomo
        דוד David
        דויד David
        דוויד David
        מרים Miriam
        רבקה Rivka
        רחל Rachel
        שרה Sara Sarah
        שרון Sharon
        שחר Shahar Shachar
        שמואל Shmuel
        שאול Shaul
        נעמי Naomi
        נטע Neta Netta
        נדב Nadav
        ניר Nir
        נתן Natan Nathan
        תמר Tamar
        תומר Tomer
        מתן Matan
        מאיר Meir
        מעיין Maayan
        מור Mor
        עמית Amit
        ענת Anat
        עינת Einat
        עדן Eden Aden
        הדר Hadar
        יגאל Yigal Igal
        נתנאל Netanel
        ישראל Israel Yisrael
        ראובן Reuven
        שגיא Sagi
        נעמה Naama
        רעות Reut
        סהר Sahar
        הילה Hila Hilla
        קרן Keren Karen
        צחי Tzahi Tzachi Zachi
        ציפי Tzipi
        רותם Rotem
        רות Ruth
        ורד Vered
        גיא Guy
        גדעון Gideon
        אסתר Ester Esther
        אלכס Alex
        מקס Max
        ויקטור Victor Viktor
        מריה Maria
        אנה Ana Anna
        אמיר Amir
        ארז Erez
        גולן Golan
        כץ Katz
        פרץ Peretz
        פרידמן Friedman Fridman
        דהן Dahan
        בר Bar
        ג'ון John
        מייקל Michael
        צ'רלי Charlie
        """.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }

    @Test func aNameIsKnownInBothScripts() {
        for name in Self.names {
            for latin in name.dropFirst() {
                #expect(NameSoundsInSwift.isSame(name[0], latin.lowercased()), "\(name[0]) \(latin)")
                #expect(SpeakerNamer.matches(name[0], latin) && SpeakerNamer.matches(latin, name[0]), "\(name[0]) \(latin)")
            }
        }
    }

    /// Every name against every other. Those that Hebrew writes in one way can't be told apart, and only those.
    @Test func noNameIsTakenForAnother() {
        var mixed: Set<String> = []
        for one in Self.names {
            for other in Self.names where one[0] != other[0] {
                for latin in other.dropFirst() where !one.contains(latin) {
                    #expect(NameSoundsInSwift.isSame(one[0], latin.lowercased()) == SpeakerNamer.matches(one[0], latin))
                    if SpeakerNamer.matches(one[0], latin) { mixed.insert("\(one[0]) \(latin)") }
                }
                #expect(SpeakerNamer.matches(one[0], other[0]) == NameSoundsInSwift.isSame(one[0], other[0]))
                if Set(one).isDisjoint(with: other), SpeakerNamer.matches(one[0], other[0]) { mixed.insert("\(one[0]) \(other[0])") }
            }
        }
        #expect(mixed.sorted() == ["מיה Maia", "מיה Maya"])
    }
}
