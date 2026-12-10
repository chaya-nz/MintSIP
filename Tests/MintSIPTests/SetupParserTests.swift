import Testing
@testable import MintSIP

// All account details here are made up.

@Test func welcomeEmail() {
    let email = """
    Hi there, welcome aboard! Here are your phone settings:

    SIP Username: 095550123
    SIP Password: Tr1cky-Pa55
    SIP Server: sip.example.net
    Display name: Front Desk

    Thanks, The Example Team
    """
    let p = SetupParser.parse(email)
    #expect(p.username == "095550123")
    #expect(p.password == "Tr1cky-Pa55")
    #expect(p.server == "sip.example.net")
    #expect(p.displayName == "Front Desk")
    #expect(p.authID.isEmpty)
}

@Test func separateAuthIDAndProxy() {
    let text = """
    Extension = 201
    Authentication ID = acct-77881
    Secret = s3cret
    Registrar = sip:pbx.example.org:5061/
    Outbound Proxy: proxy.example.org
    Transport: TLS
    """
    let p = SetupParser.parse(text)
    #expect(p.username == "201")
    #expect(p.authID == "acct-77881")
    #expect(p.password == "s3cret")
    #expect(p.server == "pbx.example.org:5061")
    #expect(p.proxy == "proxy.example.org")
    #expect(p.transport == 2)
}

@Test func sipURIWithPassword() {
    let p = SetupParser.parse("Your line: sip:alice:pw123@voip.example.com")
    #expect(p.username == "alice")
    #expect(p.password == "pw123")
    #expect(p.server == "voip.example.com")
}

@Test func userAtHostInUsernameField() {
    let p = SetupParser.parse("Username: bob@sip.example.com\nPassword: x")
    #expect(p.username == "bob")
    #expect(p.server == "sip.example.com")
}

@Test func phoneNumberOnlyUsedWithoutUsername() {
    let p = SetupParser.parse("Phone number: 09 555 0199\nVoicemail number: *98\nDomain: example.com")
    #expect(p.username == "095550199")
    #expect(p.server == "example.com")
}

@Test func unrelatedTextGivesNothing() {
    #expect(SetupParser.parse("Thanks for signing up! Call us any time.").isEmpty)
}

@Test func diagnosis() {
    #expect(SetupDiagnosis(code: 200, status: "ONLINE").title == "You're all set")
    #expect(SetupDiagnosis(code: 401, status: "").title == "The password wasn't accepted")
    #expect(SetupDiagnosis(code: nil, status: "").title == "MintSIP couldn't reach the server")
}

@Test func dialPlan() {
    #expect(DialPlan.apply("0xxxxxxxxx=>+64xxxxxxxxx", to: "0211234567") == "+64211234567")
    #expect(DialPlan.apply("0xxxxxxxxx=>+64xxxxxxxxx", to: "123") == "123")
}
