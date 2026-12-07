import Testing
import YAML

/// The official YAML test suite: every valid input must produce the expected event stream, every invalid one must
/// be rejected.
@Suite("yaml-test-suite: events")
struct YAMLTestSuiteEvents {
    @Test(arguments: TestSuiteCase.all)
    func events(_ test: TestSuiteCase) {
        var parser = YAML.Parser(bytes: test.input.span)
        var events: [YAML.Event] = []
        var failure: YAML.Error?
        do {
            while let event = try parser.next() { events.append(event) }
        } catch {
            failure = error
        }
        if test.isError {
            #expect(failure != nil, "accepted invalid YAML:\n\(EventNotation.render(events))")
        } else {
            #expect(failure == nil, "\(failure.map(String.init(describing:)) ?? "")")
            if failure == nil, let expected = test.events {
                #expect(EventNotation.render(events) == expected)
            }
        }
    }

    @Test func suiteIsComplete() {
        #expect(TestSuiteCase.all.count >= 400)
    }
}
