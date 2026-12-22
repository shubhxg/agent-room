package main

import ("os";"strconv";"time")
func main(){ d,_:=strconv.Atoi(os.Args[1]); idle,_:=strconv.Atoi(os.Args[2]); total,_:=strconv.Atoi(os.Args[3]); t0:=time.Now()
for time.Since(t0)<time.Duration(total)*time.Second { if time.Since(t0)>time.Duration(idle)*time.Second { u:=time.Now().Add(time.Duration(d)*time.Millisecond); for time.Now().Before(u){} }; time.Sleep(time.Duration(100-d)*time.Millisecond) } }
