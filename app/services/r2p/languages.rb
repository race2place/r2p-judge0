module R2p
  module Languages
    NAMES = {54 => "C++ (GCC 9.2.0)", 62 => "Java (OpenJDK 13.0.1)",
      63 => "JavaScript (Node.js 12.14.0)", 71 => "Python (3.8.1)"}.freeze
    ENTRY = {54 => "main.cpp", 62 => "Main.java", 63 => "main.js", 71 => "main.py"}.freeze
    PYTHON = "/usr/local/python-3.8.1/bin/python3"
    NODE = "/usr/local/node-12.14.0/bin/node"
    JAVA = "/usr/local/openjdk13/bin/java"

    def self.prepare(id, files)
      case id
      when 54
        ["/usr/local/gcc-9.2.0/bin/g++", "-std=c++17", *files.keys.grep(/\.cpp\z/), "-o", "program"]
      when 62
        ["/usr/local/openjdk13/bin/javac", "-J-Xmx256m", "-J-XX:+UseSerialGC", "-J-XX:TieredStopAtLevel=1", "-J-XX:ActiveProcessorCount=2",
          "-proc:none", "-encoding", "UTF-8", *files.keys]
      when 71
        [PYTHON, "-I", "-S", "-c",
          "import sys; [compile(open(f,'rb').read(),f,'exec') for f in sys.argv[1:]]", *files.keys]
      when 63
        [NODE, "-e", "const fs=require('fs'),vm=require('vm');for(const f of process.argv.slice(1)) new vm.Script(require('module').wrap(fs.readFileSync(f,'utf8')))", *files.keys]
      else raise ArgumentError
      end
    end

    def self.runtime(id, memory)
      case id
      when 54 then ["./program"]
      when 62
        [JAVA, "-XX:TieredStopAtLevel=1", "-XX:ActiveProcessorCount=2", "-XX:+UseSerialGC", "-Xmx#{memory / 2048}m",
          "-Dfile.encoding=UTF-8", "-cp", ".", "Main"]
      when 71 then [PYTHON, "-B", "-S", "main.py"]
      when 63 then [NODE, "--max-old-space-size=#{memory / 2048}", "main.js"]
      else raise ArgumentError
      end
    end

    def self.export(id, directory, files)
      return files if [71, 63].include?(id)
      names = id == 54 ? ["program"] : Dir.children(directory).grep(/\A[A-Za-z0-9_$]+\.class\z/)
      raise Sandbox::Failure if names.size > 256 || names.empty?
      total = 0
      names.to_h do |name|
        File.open(File.join(directory, name), File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
          stat = file.stat
          total += stat.size
          raise Sandbox::Failure unless stat.file? && stat.nlink == 1 && stat.size.positive? && total <= 8388608
          data = file.binmode.read
          signature = id == 54 ? "\x7fELF".b : "\xca\xfe\xba\xbe".b
          raise Sandbox::Failure unless data.bytesize == stat.size && data.start_with?(signature)
          [name, data]
        end
      end
    end
  end
end
