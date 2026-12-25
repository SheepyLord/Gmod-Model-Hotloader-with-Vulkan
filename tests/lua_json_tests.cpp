// lua_json.hpp: the table made of a JSON value must be the one util.JSONToTable makes of its text, and what that function
// might make something else of must be refused. A small stand-in for Lua's stack records what is pushed.
#include <nlohmann/json.hpp>
#include "lua_json.hpp"
#include <iostream>
#include <map>
#include <memory>
#include <variant>
#include <vector>
using Json=nlohmann::json;
static int failed=0;
static void check(bool ok,const std::string& label){std::cout<<(ok?"PASS ":"FAIL ")<<label<<"\n";failed+=!ok;}
struct Table;
using Value=std::variant<std::monostate,bool,double,std::string,std::shared_ptr<Table>>;
struct Table {std::map<double,Value> numbers;std::map<std::string,Value> strings;};
struct Lua {
 std::vector<Value> stack;size_t deepest=0;
 void put(Value v){stack.push_back(std::move(v));deepest=std::max(deepest,stack.size());}
 void PushString(const char* s,unsigned n){put(n?std::string(s,n):std::string(s));}
 void PushNumber(double n){put(n);}
 void PushBool(bool b){put(b);}
 void CreateTable(){put(std::make_shared<Table>());}
 void RawSet(int at){auto value=std::move(stack.back());stack.pop_back();auto key=std::move(stack.back());stack.pop_back();auto& table=*std::get<std::shared_ptr<Table>>(stack[stack.size()+size_t(2)+size_t(int64_t(at))]);
  if(auto* n=std::get_if<double>(&key))table.numbers[*n]=std::move(value);else table.strings[std::get<std::string>(key)]=std::move(value);}
};
static std::string show(const Value& v){
 if(auto* b=std::get_if<bool>(&v))return *b?"true":"false";
 if(auto* n=std::get_if<double>(&v)){char t[40];std::snprintf(t,sizeof t,"%.17g",*n);return t;}
 if(auto* s=std::get_if<std::string>(&v))return "'"+*s+"'";
 if(auto* t=std::get_if<std::shared_ptr<Table>>(&v)){std::string out="{";for(auto& [k,x]:(*t)->numbers)out+=show(Value(k))+"="+show(x)+",";for(auto& [k,x]:(*t)->strings)out+="'"+k+"'="+show(x)+",";return out+"}";}
 return "nil";
}
static std::string made(const char* text){auto j=Json::parse(text);if(!mmd::lua_json::certain(j))return "refused";Lua l;mmd::lua_json::push(&l,j);return l.stack.size()==1?show(l.stack[0]):"stack";}
int main(){
 check(made(R"({"a":1,"b":[true,false,"x",2.5],"c":{"d":"e"}})")=="{'a'=1,'b'={1=true,2=false,3='x',4=2.5,},'c'={'d'='e',},}","objects, lists and plain values");
 check(made("[]")=="{}"&&made("{}")=="{}"&&made(R"({"a":[],"b":""})")=="{'a'={},'b'='',}","empty ones");
 check(made(R"({"0":"a","15":"b","n1":"c"})")=="{0='a',15='b','n1'='c',}","whole numbers as keys become numbers, as in the game");
 for(auto text:{R"({"01":1})",R"({"1.5":1})",R"({"-3":1})",R"({"1e5":1})",R"({"0x10":1})",R"({" 12":1})",R"({"":1})",R"({"1234567890123456":1})"})check(made(text)=="refused",std::string("another way to write a number as a key: ")+text);
 check(made(R"({"1e5f":1})")=="refused"&&made(R"({"12ab":1})")=="refused"&&made(R"({"12gh":1,"ce":2})")=="{'12gh'=1,'ce'=2,}","keys of digits and letters");
 for(auto text:{R"(["[1 2 3]"])",R"(["{0 90 0}"])",R"(["[ -1.5 0 2]"])",R"(["[nan 0 0]"])",R"(["["])"})check(made(text)=="refused",std::string("what could be a vector or an angle: ")+text);
 check(made(R"(["[A_pose]","{x}","1 2 3","[]"])")=="{1='[A_pose]',2='{x}',3='1 2 3',4='[]',}","names in brackets are names");
 check(made(R"([null])")=="refused"&&made(R"({"a":null})")=="refused"&&made("[\"a\\u0000b\"]")=="refused","null, and a zero in a text");
 check(made(R"([1e300,-0.1,3,4294967296,0.30000000000000004])")=="{1=1.0000000000000001e+300,2=-0.10000000000000001,3=3,4=4294967296,5=0.30000000000000004,}","numbers keep every digit");
 {std::string deep;for(int i=0;i<11;i++)deep+="[";deep+="1";for(int i=0;i<11;i++)deep+="]";auto j=Json::parse(deep);Lua l;const bool sure=mmd::lua_json::certain(j);if(sure)mmd::lua_json::push(&l,j);check(sure&&l.stack.size()==1&&l.deepest<=24,"eleven levels fit on the stack");
  check(made(("["+deep+"]").c_str())=="refused","deeper ones are left to the game");}
 {Json big=Json::object();for(int i=0;i<4000;i++)big["bone "+std::to_string(i)]={{"position",{i*.1,i*.2,i*.3}},{"parent",i-1}};Lua l;check(mmd::lua_json::certain(big),"a large one");mmd::lua_json::push(&l,big);auto& t=*std::get<std::shared_ptr<Table>>(l.stack[0]);
  check(t.strings.size()==4000&&show(t.strings.at("bone 7"))==show([&]{Lua k;mmd::lua_json::push(&k,big["bone 7"]);return k.stack[0];}()),"with all of its entries");}
 std::cout<<(failed?"FAILED\n":"ALL PASSED\n");return failed?1:0;
}
