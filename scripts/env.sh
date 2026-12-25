# Source this. OSS_CAD must point to an OSS CAD Suite install in a path WITHOUT spaces.
: "${OSS_CAD:?set OSS_CAD to the oss-cad-suite directory}"
export PATH="$OSS_CAD/bin:$OSS_CAD/py3bin:$PATH"
