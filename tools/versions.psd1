# The versions the checks pin, in one place. .github/workflows/ci.yml, offline.yml and
# tools/build-dev-kit.ps1 all read this file, so the dev kit carries exactly what CI tests with.
# The Python packages for the art are pinned in tools/requirements.txt.
@{
    # PowerShell modules for the lint and the tests.
    Modules = @(
        @{ Name = 'Pester'; Version = '5.7.1' }
        @{ Name = 'PSScriptAnalyzer'; Version = '1.25.0' }
    )

    # Python for the art check (tools/check-art.py): what setup-python is asked for, and the
    # CPython the dev kit's wheels are built for.
    Python = '3.14'

    # Optional installer link for access to GitHub. CI uses the local gh substitute.
    Gh = '2.102.0'
}
