@{
    Severity     = @('Error', 'Warning', 'Information')
    ExcludeRules = @(
        # Pester runs BeforeAll, It and AfterAll in scopes of their own. The analyzer takes a variable that is set in
        # one and read in another for unused.
        'PSUseDeclaredVarsMoreThanAssignments'
        # A function from a script is loaded on its own with Import-ScriptFunction, so that it can be tested alone.
        'PSAvoidUsingInvokeExpression'
        # Scripts under test read their answers from a global variable.
        'PSAvoidGlobalVars'
        # Rules for commands other people call. These helpers stay in the tests.
        'PSAvoidUsingPositionalParameters'
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseSingularNouns'
    )
}
