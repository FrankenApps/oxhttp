//! The [public suffix list](https://publicsuffix.org): the domains under which anyone can
//! register names, e.g. `co.uk` or `github.io`.

/// The license and version as comments, an empty line, and the rules: one per line, sorted
/// by their bytes, with international names in Unicode.
/// `tool/update_public_suffixes.dart` generates the file.
const LIST: &str = include_str!("public_suffixes.txt");

/// Returns whether `domain`, in lowercase and Punycode, is a public suffix.
///
/// Like browsers, this includes every top-level domain, even one that is not on the list.
pub(crate) fn is_public_suffix(domain: &str) -> bool {
    // The root may be written out: `co.uk.` equals `co.uk`.
    let domain = domain.strip_suffix('.').unwrap_or(domain);
    let (domain, _) = idna::domain_to_unicode(domain);
    let Some((_, parent)) = domain.split_once('.') else {
        return true;
    };
    !is_listed(&format!("!{domain}")) && (is_listed(&domain) || is_listed(&format!("*.{parent}")))
}

/// Searches the rules for exactly `rule`.
fn is_listed(rule: &str) -> bool {
    let mut rules = rules();
    while !rules.is_empty() {
        let middle = rules.len() / 2;
        let start = rules[..middle]
            .iter()
            .rposition(|&byte| byte == b'\n')
            .map_or(0, |newline| newline + 1);
        let end = rules[middle..]
            .iter()
            .position(|&byte| byte == b'\n')
            .map_or(rules.len(), |newline| middle + newline);
        match rules[start..end].cmp(rule.as_bytes()) {
            std::cmp::Ordering::Equal => return true,
            std::cmp::Ordering::Less => rules = rules.get(end + 1..).unwrap_or_default(),
            std::cmp::Ordering::Greater => rules = &rules[..start],
        }
    }
    false
}

/// Returns the lines of [`LIST`] below the comments.
fn rules() -> &'static [u8] {
    LIST.split_once("\n\n")
        .map_or(&[], |(_, rules)| rules.as_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Returns all rules.
    fn all_rules() -> Vec<&'static str> {
        std::str::from_utf8(rules()).unwrap().lines().collect()
    }

    /// Returns `domain` as it appears in URLs.
    fn ascii(domain: &str) -> String {
        idna::domain_to_ascii(domain).unwrap()
    }

    #[test]
    fn contains_the_sorted_list() {
        let rules = all_rules();
        assert!(rules.len() > 10_000);
        assert!(rules.windows(2).all(|pair| pair[0] < pair[1]));
        assert!(rules.iter().all(|rule| !rule.contains(char::is_whitespace)));
        // `is_public_suffix` only expects wildcards for the first label.
        assert!(rules
            .iter()
            .all(|rule| rule.rfind('*').is_none_or(|index| index == 0)));
    }

    #[test]
    fn finds_every_rule() {
        for rule in all_rules() {
            assert!(is_listed(rule), "{rule}");
            if let Some(exception) = rule.strip_prefix('!') {
                assert!(!is_public_suffix(&ascii(exception)), "{rule}");
            } else if let Some(parent) = rule.strip_prefix("*.") {
                let parent = ascii(parent);
                assert!(is_public_suffix(&format!("any-name.{parent}")), "{rule}");
                assert!(!is_public_suffix(&format!("a.any-name.{parent}")), "{rule}");
            } else {
                let suffix = ascii(rule);
                assert!(is_public_suffix(&suffix), "{rule}");
                assert!(is_public_suffix(&format!("{suffix}.")), "{rule}");
            }
        }
    }

    #[test]
    fn finds_only_whole_rules() {
        for missing in ["", "co.u", "co.uk\n", "o.uk", "co.uk.", "\0", "\u{10ffff}"] {
            assert!(!is_listed(missing), "{missing:?}");
        }
        assert!(!is_listed("// BEGIN"));
        assert!(!is_listed("//"));
    }

    #[test]
    fn follows_the_algorithm_of_the_list() {
        for suffix in [
            "com",
            "uk",
            "co.uk",
            "github.io",
            // Wildcards: `*.ck` and `*.kawasaki.jp`.
            "ck",
            "any.ck",
            "any.kawasaki.jp",
            // International names: `公司.cn` and `中国`.
            "xn--55qx5d.cn",
            "xn--fiqs8s",
            // Not listed.
            "test",
            "localhost",
            "co.uk.",
        ] {
            assert!(is_public_suffix(suffix), "{suffix}");
        }
        for domain in [
            "example.com",
            "example.co.uk",
            "example.co.uk.",
            "user.github.io",
            "notco.uk",
            "a.any.ck",
            // Exceptions: `!www.ck` and `!city.kawasaki.jp`.
            "www.ck",
            "a.www.ck",
            "city.kawasaki.jp",
            "example.xn--55qx5d.cn",
            "xn--85x722f.xn--55qx5d.cn",
            "example.test",
            "127.0.0.1",
        ] {
            assert!(!is_public_suffix(domain), "{domain}");
        }
    }
}
