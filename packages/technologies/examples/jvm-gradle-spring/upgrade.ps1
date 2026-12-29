param(
  [Parameter(Mandatory)] [string] $Gradle,
  [Parameter(Mandatory)] [string] $Jdk17,
  [Parameter(Mandatory)] [string] $Jdk21,
  [Parameter(Mandatory)] [string] $OutputDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$Gradle = (Resolve-Path -LiteralPath $Gradle).Path
$Jdk17 = (Resolve-Path -LiteralPath $Jdk17).Path
$Jdk21 = (Resolve-Path -LiteralPath $Jdk21).Path
$root = Join-Path (Resolve-Path -LiteralPath $OutputDirectory).Path ('jvm-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
"JVM fixtures $root"
$oldHome = $env:GRADLE_USER_HOME
Push-Location -LiteralPath $root
try {
  $env:GRADLE_USER_HOME = Join-Path $root 'gradle-home'
  & $Gradle --version
  if ($LASTEXITCODE) { throw 'Gradle not found' }
  "rootProject.name = 'consumer'" | Set-Content settings.gradle
  @"
org.gradle.java.installations.auto-detect=false
org.gradle.java.installations.auto-download=false
org.gradle.java.installations.paths=$($Jdk17.Replace('\','/')),$($Jdk21.Replace('\','/'))
"@ | Set-Content gradle.properties
  @'
plugins { id 'java' }
def releaseLevel = providers.gradleProperty('releaseLevel').get().toInteger()
def runtimeLevel = providers.gradleProperty('runtimeLevel').get().toInteger()
def lib = providers.gradleProperty('lib').get()
dependencies { implementation files("lib-${lib}.jar") }
tasks.compileJava {
    options.release.set(releaseLevel)
    doFirst {
        println "Gradle JVM=${System.getProperty('java.version')}"
        println "compiler=${javaCompiler.get().metadata.languageVersion} release=$releaseLevel runtime=$runtimeLevel lib=$lib"
    }
}
tasks.register('smoke', JavaExec) {
    classpath = sourceSets.main.runtimeClasspath
    mainClass = 'Main'
    javaLauncher = javaToolchains.launcherFor { languageVersion = JavaLanguageVersion.of(runtimeLevel) }
}
tasks.check { dependsOn tasks.smoke }
'@ | Set-Content build.gradle
  New-Item -ItemType Directory -Path 'src/main/java' | Out-Null
  @'
public class Main {
    public static void main(String[] args) {
        System.out.println("app runtime=" + Runtime.version());
        String result = example.Library.first(java.util.List.of("ok"));
        if (!"ok".equals(result)) throw new AssertionError(result);
        System.out.println("behavior=" + result);
    }
}
'@ | Set-Content src/main/java/Main.java
  foreach ($version in 1,2) {
    $target = @(17,21)[$version-1]
    $method = @('get(0)','getFirst()')[$version-1]
    "package example; public class Library { public static String first(java.util.List<String> values) { return values.$method; } }" | Set-Content Library.java
    javac --release $target -d "classes-$version" Library.java
    if ($LASTEXITCODE) { throw 'Library compilation failed' }
    jar --create --file "lib-$version.jar" -C "classes-$version" .
    if ($LASTEXITCODE) { throw 'Library packaging failed' }
  }
  function Invoke-UpgradeCheck([string]$case,[int]$lib,[int]$release,[int]$runtime,[string]$failure='') {
    "Case $case"
    & $Gradle --offline --no-daemon --console=plain clean check "-Plib=$lib" "-PreleaseLevel=$release" "-PruntimeLevel=$runtime" 2>&1 |
      ForEach-Object { "$_" } | Tee-Object -FilePath "$case.log"
    $exitCode = $LASTEXITCODE
    $log = Get-Content -Raw -LiteralPath "$case.log"
    if ($failure) {
      if ($log -notmatch '(?m)^> Task :compileJava\s*$' -or
          $log -notmatch '(?m)^> Task :smoke FAILED\s*$') {
        throw "Expected successful compilation followed by launcher failure in $case"
      }
      if ($exitCode -eq 0 -or $log -notmatch $failure) { throw "Missing $failure in $case" }
    } elseif ($exitCode -or $log -notmatch 'behavior=ok' -or $log -notmatch "app runtime=$runtime\.") {
      throw "Unexpected smoke result for $case"
    }
    "Verified $case exit=$exitCode"
  }
  Invoke-UpgradeCheck baseline 1 17 17
  Invoke-UpgradeCheck libraryOnly 2 17 17 'UnsupportedClassVersionError: example/Library'
  Invoke-UpgradeCheck targetOnly 2 21 17 'UnsupportedClassVersionError: Main'
  Invoke-UpgradeCheck runtimeOnly 2 17 21
  Invoke-UpgradeCheck aligned 2 21 21
  Invoke-UpgradeCheck rollback 1 17 17
} finally {
  $env:GRADLE_USER_HOME = $oldHome
  Pop-Location
}
